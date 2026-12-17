import XCTest
@testable import Pulsr

final class WidgetTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    /// 17 Dec 2026 at h:min.
    private func t(_ h: Int, _ min: Int = 0, day: Int = 17) -> Date { date(2026, 12, day, h, min) }

    /// A day with scores, a bedtime at 22:40 and a weigh-in yesterday (not due): the default state.
    private func snapshot(generated: Date? = nil, bedtime: Date? = nil, lastWeighIn: Date? = nil,
                          workoutStart: Date? = nil, hasDay: Bool = true) -> WidgetSnapshot {
        WidgetSnapshot(
            generatedAt: generated ?? t(7),
            source: .health, usesPounds: false,
            day: hasDay ? .init(date: t(0), recovery: 70, zone: .green, verdict: .primed, strain: 3, strainTargetLow: 14,
                                strainTargetHigh: 18, sleepPerformance: 88, hoursSlept: 7 * 3600, sleepNeeded: 7.5 * 3600) : nil,
            bedtime: bedtime ?? t(22, 40),
            tonightSleepNeed: 7.5 * 3600,
            body: .init(lastWeighIn: lastWeighIn ?? t(7, day: 16), weightKg: 80, bodyFat: 0.2, leanMassKg: 64,
                        weightChange30Kg: -1, bodyFatChange30: -0.01, recentWeightsKg: [81, 80.5, 80]),
            bodyAge: nil, journalFilledToday: false,
            workout: workoutStart.map { .init(sessionID: UUID(), routineName: "Push", start: $0, setsDone: 3, setsTotal: 12,
                                              exercises: [.init(name: "Bench", done: 3, total: 4)], updatedAt: $0) },
            workoutDoneToday: nil, nextRoutineName: nil)
    }

    private func state(_ s: WidgetSnapshot?, _ now: Date) -> WidgetState { WidgetRule.state(s, now: now, calendar: cal) }

    // MARK: State rule

    func testNoSnapshotOrNoDayIsNoData() {
        XCTAssertEqual(state(nil, t(9)), .noData)
        XCTAssertEqual(state(snapshot(hasDay: false), t(15)), .noData)
    }

    func testDefaultIsToday() {
        XCTAssertEqual(state(snapshot(), t(9)), .today)
        XCTAssertEqual(state(snapshot(), t(15)), .today)
    }

    func testWorkoutWinsOverWeighInAndEvening() {
        // Weighed this morning and inside the evening window of a 09:00 bedtime: the workout still wins.
        let s = snapshot(bedtime: t(9), lastWeighIn: t(7), workoutStart: t(8))
        XCTAssertEqual(state(s, t(8, 30)), .workout)
        let evening = snapshot(workoutStart: t(21))
        XCTAssertEqual(state(evening, t(21, 30)), .workout)
    }

    func testWorkoutStartedThreeHoursAgoIsNoLongerInProgress() {
        let s = snapshot(workoutStart: t(13))
        XCTAssertEqual(state(s, t(15, 59)), .workout)
        XCTAssertEqual(state(s, t(16)), .today, "exactly 3 h counts as forgotten")
        XCTAssertEqual(state(s, t(19)), .today)
    }

    func testWeighedTodayShowsBodyUntilNoon() {
        let s = snapshot(lastWeighIn: t(7, 5))
        XCTAssertEqual(state(s, t(7, 10)), .body)
        XCTAssertEqual(state(s, t(11, 59)), .body)
        XCTAssertEqual(state(s, t(12)), .today)
        XCTAssertEqual(WidgetRule.weighInStatus(s, now: t(9), calendar: cal), .weighedToday)
    }

    func testWeighInDueAfterThreeDaysLikeTheReminder() {
        let twoDays = snapshot(lastWeighIn: t(20, day: 15))
        XCTAssertEqual(state(twoDays, t(8)), .today)
        XCTAssertEqual(WidgetRule.weighInStatus(twoDays, now: t(8), calendar: cal), .notDue)
        let threeDays = snapshot(lastWeighIn: t(23, day: 14))
        XCTAssertEqual(state(threeDays, t(0, 1)), .body, "due from midnight of the third day")
        XCTAssertEqual(state(threeDays, t(11, 59)), .body)
        XCTAssertEqual(state(threeDays, t(12)), .today)
        XCTAssertEqual(WidgetRule.weighInStatus(threeDays, now: t(8), calendar: cal), .due(days: 3))
    }

    func testNoWeighInsNeverShowsBody() {
        var s = snapshot()
        s.body = nil
        XCTAssertEqual(state(s, t(8)), .today)
    }

    func testWeighInMorningOutranksEvening() {
        // A 09:00 bedtime (night shift): its window 07:00–11:00 overlaps the weigh-in morning.
        let s = snapshot(bedtime: t(9), lastWeighIn: t(7))
        XCTAssertEqual(state(s, t(8)), .body)
        var notWeighed = s
        notWeighed.body?.lastWeighIn = t(7, day: 16)
        XCTAssertEqual(state(notWeighed, t(8)), .evening)
    }

    func testEveningWindowEdges() {
        let s = snapshot(bedtime: t(22, 40))
        XCTAssertEqual(state(s, t(20, 39)), .today)
        XCTAssertEqual(state(s, t(20, 40)), .evening, "2 h before, included")
        XCTAssertEqual(state(s, t(23, 59)), .evening)
        XCTAssertEqual(state(s, t(0, 39, day: 18)), .evening, "the window crosses midnight")
        XCTAssertEqual(state(s, t(0, 40, day: 18)), .today, "2 h after, excluded")
        XCTAssertEqual(state(s, t(21, day: 19)), .evening, "the time of day repeats on later nights")
    }

    func testBedtimeAfterMidnight() {
        let s = snapshot(bedtime: t(0, 30, day: 18))
        XCTAssertEqual(state(s, t(22, 29)), .today)
        XCTAssertEqual(state(s, t(22, 30)), .evening)
        XCTAssertEqual(state(s, t(1, 0, day: 18)), .evening)
        XCTAssertEqual(state(s, t(2, 29, day: 18)), .evening)
        XCTAssertEqual(state(s, t(2, 30, day: 18)), .today)
    }

    func testNoBedtimeNoEvening() {
        var s = snapshot()
        s.bedtime = nil
        XCTAssertEqual(state(s, t(22)), .today)
    }

    // MARK: Stale

    func testStaleAfterSixHoursOrANewDay() {
        let s = snapshot(generated: t(7))
        XCTAssertFalse(WidgetRule.isStale(s, now: t(12, 59), calendar: cal))
        XCTAssertTrue(WidgetRule.isStale(s, now: t(13), calendar: cal))
        let late = snapshot(generated: t(23, 50))
        XCTAssertFalse(WidgetRule.isStale(late, now: t(23, 55), calendar: cal))
        XCTAssertTrue(WidgetRule.isStale(late, now: t(0, 10, day: 18), calendar: cal), "a new day makes yesterday's numbers stale")
        XCTAssertFalse(WidgetRule.isStale(nil, now: t(9), calendar: cal))
    }

    // MARK: Timeline

    func testTimelinePlansEachChangeOnce() {
        let s = snapshot(generated: t(6, 50), bedtime: t(22, 40), lastWeighIn: t(6, 45))
        let e = WidgetTimelinePlanner.entries(s, now: t(7), calendar: cal)
        XCTAssertEqual(e, [
            .init(date: t(7), state: .body, isStale: false),
            .init(date: t(12), state: .today, isStale: false),
            .init(date: t(12, 50), state: .today, isStale: true),
            .init(date: t(20, 40), state: .evening, isStale: true),
            .init(date: t(0, 40, day: 18), state: .today, isStale: true),
        ])
    }

    func testTimelineEndsTheWorkoutAfterThreeHours() {
        let s = snapshot(generated: t(18, 25), bedtime: t(22, 40), workoutStart: t(18))
        let e = WidgetTimelinePlanner.entries(s, now: t(18, 30), calendar: cal)
        XCTAssertEqual(e.first, .init(date: t(18, 30), state: .workout, isStale: false))
        XCTAssertEqual(e[1], .init(date: t(21), state: .evening, isStale: false), "the evening waits for the workout to age out")
        XCTAssertEqual(e[2], .init(date: t(0, day: 18), state: .evening, isStale: true))
        XCTAssertEqual(e[3], .init(date: t(0, 40, day: 18), state: .today, isStale: true))
    }

    func testTimelineIsSortedMergedAndWithinTheHorizon() {
        let s = snapshot(generated: t(1), bedtime: t(23, 30), lastWeighIn: t(8, day: 13))
        let now = t(1, 5)
        let e = WidgetTimelinePlanner.entries(s, now: now, calendar: cal)
        XCTAssertEqual(e.first?.date, now)
        XCTAssertEqual(e.map(\.date), e.map(\.date).sorted())
        XCTAssertTrue(e.allSatisfy { $0.date <= now.addingTimeInterval(WidgetTimelinePlanner.horizon) })
        for (a, b) in zip(e, e.dropFirst()) {
            XCTAssertFalse(a.state == b.state && a.isStale == b.isStale, "neighbours differ")
        }
        // Every entry agrees with the rule at its own time.
        for entry in e {
            XCTAssertEqual(entry.state, WidgetRule.state(s, now: entry.date, calendar: cal))
        }
    }

    func testTimelineWithoutSnapshotIsOneNoDataEntry() {
        XCTAssertEqual(WidgetTimelinePlanner.entries(nil, now: t(9), calendar: cal), [.init(date: t(9), state: .noData, isStale: false)])
    }

    func testRefreshIntervalRespectsTheBudget() {
        XCTAssertGreaterThanOrEqual(WidgetTimelinePlanner.refreshInterval, 30 * 60)
        XCTAssertLessThanOrEqual(WidgetTimelinePlanner.refreshInterval, 60 * 60)
    }

    // MARK: JSON and storage

    func testJSONRoundTripAndSize() throws {
        var s = snapshot(workoutStart: t(18))
        s.body?.recentWeightsKg = Array(repeating: 92.345678, count: 30)
        s.workout?.exercises = (0..<10).map { .init(name: "Exercise number \($0)", done: 2, total: 4) }
        s.bodyAge = .init(bodyAge: 31.4, realAge: 34)
        s.workoutDoneToday = "Pull"
        s.nextRoutineName = "Legs"
        let data = try s.encoded()
        XCTAssertEqual(WidgetSnapshot.decode(data), s)
        XCTAssertLessThan(data.count, 4096, "the widget reads this on every timeline: keep it small")
    }

    func testDecodeRejectsAnotherVersionAndGarbage() throws {
        var s = snapshot()
        s.version = WidgetSnapshot.currentVersion + 1
        XCTAssertNil(WidgetSnapshot.decode(try s.encoded()))
        XCTAssertNil(WidgetSnapshot.decode(Data("not json".utf8)))
    }

    func testStoreSavesAndLoadsAndToleratesNoContainer() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("widget-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let s = snapshot()
        XCTAssertTrue(WidgetSnapshotStore.save(s, to: url))
        XCTAssertEqual(WidgetSnapshotStore.load(from: url), s)
        XCTAssertFalse(WidgetSnapshotStore.save(s, to: nil), "no App Group: nothing written, no crash")
        XCTAssertNil(WidgetSnapshotStore.load(from: nil))
    }

    // MARK: Links

    func testLinks() {
        for link in WidgetLink.allCases { XCTAssertEqual(WidgetLink(url: link.url), link) }
        XCTAssertEqual(WidgetLink.body.url.absoluteString, "pulsr://body")
        XCTAssertNil(WidgetLink(url: URL(string: "pulsr://gym/session/\(UUID().uuidString)")!), "the gym link is not a widget link")
        XCTAssertNil(WidgetLink(url: URL(fileURLWithPath: "/tmp/body.csv")))
        let id = UUID()
        XCTAssertEqual(GymActivityLink.sessionID(from: GymActivityLink.url(for: id)), id, "the session link keeps working")
    }

    // MARK: Building from the app's models

    private func inputs(days: [DayScores] = [], body: [BodyMeasurement] = [], imported: [Date] = [],
                        journal: [String: [String: Bool]] = [:], sessions: [GymSession] = [],
                        routines: [WorkoutRoutine] = [], source: WidgetSnapshot.Source = .health) -> WidgetSnapshotBuilder.Inputs {
        WidgetSnapshotBuilder.Inputs(generatedAt: t(7), source: source, usesPounds: false, days: days, profile: UserProfile(),
                                     body: body, importedWeighIns: imported, bodyAge: nil, journal: journal,
                                     sessions: sessions, routines: routines, bedtime: .some(t(22, 40)))
    }

    func testBuildingWithNoDataGivesTheNoDataState() {
        let s = WidgetSnapshotBuilder.build(inputs(), now: t(9), calendar: cal)
        XCTAssertNil(s.day)
        XCTAssertNil(s.body)
        XCTAssertNil(s.workout)
        XCTAssertNil(s.bedtime, "no day, no bedtime")
        XCTAssertFalse(s.journalFilledToday)
        XCTAssertEqual(WidgetRule.state(s, now: t(9), calendar: cal), .noData)
        XCTAssertEqual(WidgetRule.state(s, now: t(21), calendar: cal), .noData)
    }

    func testBuildingTheDay() {
        var raw = RawDay(date: t(0))
        raw.sleep = SleepSession(segments: [SleepSegment(stage: .core, start: t(23, day: 16), end: t(6, 30))])
        var d = DayScores(raw: raw)
        d.recovery = 45
        d.sleepPerformance = 81
        d.sleepNeed = 8 * 3600
        d.strain = 0   // no heart rate loaded: unknown, not zero
        let s = WidgetSnapshotBuilder.build(inputs(days: [d]), now: t(9), calendar: cal)
        XCTAssertEqual(s.day?.recovery, 45)
        XCTAssertEqual(s.day?.zone, .yellow)
        XCTAssertEqual(s.day?.verdict, .maintaining)
        XCTAssertNil(s.day?.strain)
        XCTAssertEqual(s.day?.strainTargetLow, 10)
        XCTAssertEqual(s.day?.strainTargetHigh, 14)
        XCTAssertEqual(s.day?.hoursSlept, 7.5 * 3600)
        XCTAssertEqual(s.bedtime, t(22, 40))
        XCTAssertNotNil(s.tonightSleepNeed)
        XCTAssertEqual(s.source, .health)

        var withHR = d
        withHR.raw.heartRate = [HeartRatePoint(date: t(8), bpm: 90)]
        withHR.strain = 6.2
        withHR.recovery = nil
        let s2 = WidgetSnapshotBuilder.build(inputs(days: [withHR], source: .demo), now: t(9), calendar: cal)
        XCTAssertEqual(s2.day?.strain, 6.2)
        XCTAssertNil(s2.day?.verdict, "no recovery, no verdict: the widget says there is no sleep data")
        XCTAssertEqual(s2.source, .demo)
    }

    func testBuildingTheBodyUsesTheLatestWeighInLikeTheReminder() {
        let body = [
            BodyMeasurement(date: cal.startOfDay(for: t(0, day: 1)), weight: 82, bodyFat: 0.22),
            BodyMeasurement(date: cal.startOfDay(for: t(0, day: 10)), weight: 81, bodyFat: 0.21, leanMass: 64),
            BodyMeasurement(date: cal.startOfDay(for: t(0, day: 16)), weight: 80.5),
        ]
        let s = WidgetSnapshotBuilder.build(inputs(body: body, imported: [t(6, 50, day: 16)]), now: t(9), calendar: cal)
        XCTAssertEqual(s.body?.lastWeighIn, t(6, 50, day: 16), "an import's exact time beats the Health day")
        XCTAssertEqual(s.body?.weightKg, 80.5)
        XCTAssertEqual(s.body?.bodyFat, 0.21)
        XCTAssertEqual(s.body?.leanMassKg, 64)
        XCTAssertEqual(s.body?.weightChange30Kg ?? 0, -1.5, accuracy: 0.0001)
        XCTAssertEqual(s.body?.recentWeightsKg, [82, 81, 80.5])
    }

    func testBuildingJournalAndGym() {
        let bench = Exercise.custom("Bench", muscle: MuscleGroup.allCases[0])
        let push = WorkoutRoutine(name: "Push"), pull = WorkoutRoutine(name: "Pull")
        let done = GymSession(date: t(0), start: t(7), end: t(8), routineID: push.id, routineName: "Push", exercises: [])
        let live = GymSession(date: t(0), start: t(18), routineID: pull.id, routineName: "Pull", exercises: [
            SessionExercise(exercise: bench, sets: [PerformedSet(reps: 8, done: true), PerformedSet(reps: 8), PerformedSet(reps: 8)],
                            restSeconds: 90),
        ])
        let key = ReminderPlanner.journalKey(t(9), calendar: cal)
        let s = WidgetSnapshotBuilder.build(inputs(journal: [key: ["alcohol": false]], sessions: [done, live], routines: [push, pull]),
                                            now: t(18, 30), calendar: cal)
        XCTAssertTrue(s.journalFilledToday)
        XCTAssertEqual(s.workout?.sessionID, live.id)
        XCTAssertEqual(s.workout?.setsDone, 1)
        XCTAssertEqual(s.workout?.setsTotal, 3)
        XCTAssertEqual(s.workout?.exercises, [.init(name: "Bench", done: 1, total: 3)])
        XCTAssertEqual(s.workoutDoneToday, "Push")
        XCTAssertEqual(s.nextRoutineName, "Push", "after Pull comes Push again (wraps)")

        let empty = WidgetSnapshotBuilder.build(inputs(journal: [key: [:]]), now: t(9), calendar: cal)
        XCTAssertFalse(empty.journalFilledToday, "a day with no answers is not filled")
    }
}
