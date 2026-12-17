import XCTest
@testable import Pulsr

final class ScoreEngineTests: XCTestCase {
    private let cal = Calendar.current
    private var day0: Date { cal.startOfDay(for: Date(timeIntervalSinceReferenceDate: 800_000_000)) }

    private func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: day0)! }

    /// A plain night: 23:00 the evening before → 07:00, all core sleep.
    private func night(endingOn date: Date, hours: Double = 8) -> SleepSession {
        let end = date.addingTimeInterval(7 * 3600)
        return SleepSession(segments: [SleepSegment(stage: .core, start: end.addingTimeInterval(-hours * 3600), end: end)])
    }

    private func rawDay(_ offset: Int, hrv: Double? = 50, rhr: Double? = 55, heartRate: [HeartRatePoint] = []) -> RawDay {
        var raw = RawDay(date: day(offset))
        raw.sleep = night(endingOn: raw.date)
        raw.hrv = hrv
        raw.restingHR = rhr
        raw.respiratoryRate = 15
        raw.heartRate = heartRate
        raw.steps = 8000
        return raw
    }

    /// One sample per minute at a constant heart rate.
    private func steadyHeartRate(on date: Date, bpm: Double, minutes: Int, fromHour: Double = 10) -> [HeartRatePoint] {
        (0..<minutes).map { HeartRatePoint(date: date.addingTimeInterval(fromHour * 3600 + Double($0) * 60), bpm: bpm) }
    }

    // MARK: Baselines

    func testBaselineWithoutSamplesIsThePrior() {
        let prior = Baseline(mean: 60, sd: 5, samples: 0)
        let b = ScoreEngine.baseline([], prior: prior)
        XCTAssertEqual(b?.mean ?? 0, 60, accuracy: 0.0001)
        XCTAssertEqual(b?.sd ?? 0, 5, accuracy: 0.0001)
    }

    func testBaselineShrinksTowardPrior() {
        let b = ScoreEngine.baseline([50, 50, 50, 50], prior: Baseline(mean: 60, sd: 5, samples: 0))
        XCTAssertEqual(b?.mean ?? 0, 55, accuracy: 0.0001)   // 4 samples vs. a prior worth 4 nights
        XCTAssertEqual(b?.samples, 4)
    }

    func testBaselineWithoutPriorNeedsThreeSamples() {
        XCTAssertNil(ScoreEngine.baseline([1, 2], prior: nil))
        XCTAssertNotNil(ScoreEngine.baseline([1, 2, 3], prior: nil))
    }

    // MARK: Recovery

    func testRecoveryNeedsHRV() {
        let scores = ScoreEngine.score([rawDay(0, hrv: nil)], profile: UserProfile())
        XCTAssertNil(scores[0].recovery)
    }

    func testRecoveryRisesWithHRVAndFallsWithRestingHR() {
        let hrvBase = Baseline(mean: log(50), sd: 0.2, samples: 30), rhrBase = Baseline(mean: 55, sd: 3, samples: 30)
        func rec(hrv: Double, rhr: Double) -> Double {
            var raw = RawDay(date: day0); raw.hrv = hrv; raw.restingHR = rhr
            return ScoreEngine.recovery(raw: raw, hrvBase: hrvBase, rhrBase: rhrBase, respBase: nil, sleepPerformance: nil)!
        }
        XCTAssertGreaterThan(rec(hrv: 70, rhr: 55), rec(hrv: 50, rhr: 55))
        XCTAssertLessThan(rec(hrv: 50, rhr: 62), rec(hrv: 50, rhr: 55))
        XCTAssertEqual(rec(hrv: 50, rhr: 55), 100 / (1 + exp(-0.35)), accuracy: 0.01)   // an average night ≈ 59 %
        XCTAssert((1...99).contains(rec(hrv: 500, rhr: 30)))
        XCTAssert((1...99).contains(rec(hrv: 5, rhr: 100)))
    }

    func testCalibratingUntilSevenNights() {
        let scores = ScoreEngine.score((0..<9).map { rawDay($0) }, profile: UserProfile())
        XCTAssertTrue(scores[6].isCalibrating)
        XCTAssertFalse(scores[7].isCalibrating)
    }

    func testRecoveryZones() {
        XCTAssertEqual(RecoveryZone(67), .green)
        XCTAssertEqual(RecoveryZone(66.9), .yellow)
        XCTAssertEqual(RecoveryZone(33.9), .red)
    }

    // MARK: Strain

    func testStrainIsZeroAtRestAndBoundedAt21() {
        let profile = UserProfile()
        let rest = ScoreEngine.strain(heartRate: steadyHeartRate(on: day0, bpm: 60, minutes: 600), restingHR: 55, profile: profile, workouts: [])
        XCTAssertEqual(rest.strain, 0, accuracy: 0.0001)
        let hard = ScoreEngine.strain(heartRate: steadyHeartRate(on: day0, bpm: 185, minutes: 600), restingHR: 55, profile: profile, workouts: [])
        XCTAssertGreaterThan(hard.strain, 20)
        XCTAssertLessThanOrEqual(hard.strain, 21)
    }

    func testStrainGrowsWithDuration() {
        let profile = UserProfile()
        func strain(_ minutes: Int) -> Double {
            ScoreEngine.strain(heartRate: steadyHeartRate(on: day0, bpm: 150, minutes: minutes), restingHR: 55, profile: profile, workouts: []).strain
        }
        XCTAssertGreaterThan(strain(60), strain(30))
    }

    func testWorkoutStrainOnlyCountsMinutesInsideTheWorkout() {
        let hr = steadyHeartRate(on: day0, bpm: 150, minutes: 60)
        let workout = WorkoutSummary(name: "Running", symbol: "figure.run", start: hr[0].date, end: hr[29].date, isStrength: false)
        let result = ScoreEngine.strain(heartRate: hr, restingHR: 55, profile: UserProfile(), workouts: [workout])
        let perWorkout = result.perWorkout[workout.id] ?? 0
        XCTAssertGreaterThan(perWorkout, 0)
        XCTAssertLessThan(perWorkout, result.strain)
    }

    func testFillGapsInterpolatesShortGapsOnly() {
        let t = day0
        let short = ScoreEngine.fillGaps([HeartRatePoint(date: t, bpm: 60), HeartRatePoint(date: t.addingTimeInterval(300), bpm: 110)])
        XCTAssertEqual(short.count, 6)
        XCTAssertEqual(short[1].bpm, 70, accuracy: 0.0001)
        let long = ScoreEngine.fillGaps([HeartRatePoint(date: t, bpm: 60), HeartRatePoint(date: t.addingTimeInterval(3600), bpm: 110)])
        XCTAssertEqual(long.count, 2)
    }

    func testZoneIndex() {
        XCTAssertEqual(ScoreEngine.zoneIndex(bpm: 90, maxHR: 200), 0)
        XCTAssertEqual(ScoreEngine.zoneIndex(bpm: 100, maxHR: 200), 1)
        XCTAssertEqual(ScoreEngine.zoneIndex(bpm: 150, maxHR: 200), 3)
        XCTAssertEqual(ScoreEngine.zoneIndex(bpm: 195, maxHR: 200), 5)
    }

    func testDaysWithoutHeartRateAreMarkedUnknown() {
        let hr = steadyHeartRate(on: day(1), bpm: 150, minutes: 45)
        let scores = ScoreEngine.score([rawDay(0), rawDay(1, heartRate: hr)], profile: UserProfile())
        XCTAssertFalse(scores[0].hasHeartRate)
        XCTAssertTrue(scores[1].hasHeartRate)
        XCTAssertGreaterThan(scores[1].strain, 0)
    }

    // MARK: Sleep

    func testSleepNeedAddsStrainAndCappedDebt() {
        let profile = UserProfile()
        XCTAssertEqual(ScoreEngine.sleepNeed(profile: profile, previousStrain: nil, recent: []), 7.75 * 3600, accuracy: 1)
        XCTAssertEqual(ScoreEngine.sleepNeed(profile: profile, previousStrain: 20, recent: []), (7.75 + 0.6) * 3600, accuracy: 1)

        let short = (0..<3).map { i -> DayScores in
            var raw = RawDay(date: day(i)); raw.sleep = night(endingOn: raw.date, hours: 3)
            return DayScores(raw: raw)
        }
        // 3 × 4.75 h shortfall × 0.25 = 3.56 h, capped at 1.5 h.
        XCTAssertEqual(ScoreEngine.sleepNeed(profile: profile, previousStrain: nil, recent: short), (7.75 + 1.5) * 3600, accuracy: 1)
    }

    func testConsistency() {
        let a = night(endingOn: day(0)), b = night(endingOn: day(1))
        XCTAssertEqual(ScoreEngine.consistency(b, previous: [a]) ?? 0, 1, accuracy: 0.0001)
        XCTAssertNil(ScoreEngine.consistency(b, previous: []))
        // One hour later to bed and to rise → 60 of 120 minutes off.
        let end = day(1).addingTimeInterval(8 * 3600)
        let late = SleepSession(segments: [SleepSegment(stage: .core, start: end.addingTimeInterval(-8 * 3600), end: end)])
        XCTAssertEqual(ScoreEngine.consistency(late, previous: [a]) ?? 0, 0.5, accuracy: 0.0001)
    }

    func testSleepPerformanceOfAFullConsistentNight() {
        let scores = ScoreEngine.score([rawDay(0), rawDay(1)], profile: UserProfile())
        XCTAssertEqual(scores[1].sleepPerformance ?? 0, 100, accuracy: 0.01)
        XCTAssertEqual(scores[1].sleepEfficiency ?? 0, 1, accuracy: 0.0001)
    }

    func testMainBlockDropsADaytimeNap() {
        let wake = day0.addingTimeInterval(7 * 3600)
        let nightSegments = [
            SleepSegment(stage: .core, start: wake.addingTimeInterval(-8 * 3600), end: wake.addingTimeInterval(-4 * 3600)),
            SleepSegment(stage: .awake, start: wake.addingTimeInterval(-4 * 3600), end: wake.addingTimeInterval(-3.75 * 3600)),
            SleepSegment(stage: .deep, start: wake.addingTimeInterval(-3.75 * 3600), end: wake),
        ]
        let nap = SleepSegment(stage: .core, start: day0.addingTimeInterval(13 * 3600), end: day0.addingTimeInterval(14 * 3600))
        let main = SleepSession(segments: SleepSession.mainBlock([nap] + nightSegments))   // input order must not matter
        XCTAssertEqual(main.segments, nightSegments)
        XCTAssertEqual(main.inBed, 8 * 3600, accuracy: 1)
        XCTAssertEqual(main.end, wake)
    }

    func testMainBlockKeepsANightWithAShortUnrecordedGap() {
        let start = day0.addingTimeInterval(-3600)
        let segments = [
            SleepSegment(stage: .core, start: start, end: start.addingTimeInterval(3 * 3600)),
            SleepSegment(stage: .rem, start: start.addingTimeInterval(3.5 * 3600), end: start.addingTimeInterval(7 * 3600)),
        ]
        XCTAssertEqual(SleepSession.mainBlock(segments).count, 2)
        XCTAssertTrue(SleepSession.mainBlock([]).isEmpty)
    }

    // MARK: Stress

    func testStressSkipsWorkoutsAndBucketsByQuarterHour() {
        let hr = steadyHeartRate(on: day0, bpm: 120, minutes: 30)
        let workout = WorkoutSummary(name: "Running", symbol: "figure.run", start: hr[0].date, end: hr[14].date, isStrength: false)
        let points = ScoreEngine.stress(heartRate: hr, restingHR: 55, maxHR: 190, sleep: nil, workouts: [workout])
        XCTAssertEqual(points.count, 1)
        XCTAssertEqual(points[0].level, 3, accuracy: 0.0001)
        XCTAssert(ScoreEngine.stress(heartRate: [], restingHR: 55, maxHR: 190, sleep: nil, workouts: []).isEmpty)
    }

    // MARK: Body age

    func testBodyAgeNeedsAWeek() {
        let profile = UserProfile()
        XCTAssertNil(ScoreEngine.bodyAge(days: ScoreEngine.score((0..<6).map { rawDay($0) }, profile: profile), profile: profile))
    }

    func testBodyAgeZoneFactorIgnoresDaysWithoutHeartRate() {
        let profile = UserProfile()
        // 30 days; only the last 10 have heart rate, each with 30 minutes in zone 3 (≈ 72 % of max).
        let zone3 = profile.maxHeartRate * 0.72
        let raws = (0..<30).map { i in rawDay(i, heartRate: i >= 20 ? steadyHeartRate(on: day(i), bpm: zone3, minutes: 30) : []) }
        let result = ScoreEngine.bodyAge(days: ScoreEngine.score(raws, profile: profile), profile: profile)
        let zone = result?.factors.first { $0.name == "Zone 2–3 per week" }
        XCTAssertEqual(zone?.value, "210 min")   // 30 min/day × 7, not diluted by the 20 unknown days

        let noHeartRate = ScoreEngine.bodyAge(days: ScoreEngine.score((0..<30).map { rawDay($0) }, profile: profile), profile: profile)
        XCTAssertNotNil(noHeartRate)
        XCTAssertNil(noHeartRate?.factors.first { $0.name == "Zone 2–3 per week" })
    }

    func testBodyAgeIsCappedAtTwelveYears() {
        let profile = UserProfile()
        let raws = (0..<30).map { i -> RawDay in
            var raw = rawDay(i, hrv: 15, rhr: 90)
            raw.sleep = night(endingOn: raw.date, hours: 4)
            raw.steps = 500
            raw.vo2Max = 20
            return raw
        }
        let result = ScoreEngine.bodyAge(days: ScoreEngine.score(raws, profile: profile), profile: profile)
        XCTAssertEqual(result?.difference ?? 0, 12, accuracy: 0.0001)
    }

    // MARK: Profile

    func testMaxHeartRate() {
        var profile = UserProfile()
        profile.age = 40
        XCTAssertEqual(profile.maxHeartRate, 180, accuracy: 0.0001)
        profile.maxHeartRateOverride = 195
        XCTAssertEqual(profile.maxHeartRate, 195, accuracy: 0.0001)
    }
}
