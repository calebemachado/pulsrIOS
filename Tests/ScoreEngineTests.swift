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

final class BodyMeasurementTests: XCTestCase {
    private let cal = Calendar.current
    private var day0: Date { cal.startOfDay(for: Date(timeIntervalSinceReferenceDate: 800_000_000)) }
    private func at(_ day: Int, hour: Double = 7) -> Date { cal.date(byAdding: .day, value: day, to: day0)!.addingTimeInterval(hour * 3600) }

    func testDailyMergesMetricsAndKeepsTheLastReadingOfADay() {
        let result = BodyMeasurement.daily(
            weights: [BodySample(date: at(0, hour: 20), value: 80.4), BodySample(date: at(0), value: 80), BodySample(date: at(2), value: 79)],
            bodyFats: [BodySample(date: at(0), value: 0.2)],
            bmis: [], leanMasses: [], calendar: cal)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].weight, 80.4)   // the evening reading, even though it was listed first
        XCTAssertEqual(result[0].bodyFat, 0.2)
        XCTAssertNil(result[1].bodyFat)
        XCTAssertLessThan(result[0].date, result[1].date)
    }

    func testDerivedMasses() {
        var m = BodyMeasurement(date: day0, weight: 80, bodyFat: 0.25)
        XCTAssertEqual(m.fatMass ?? 0, 20, accuracy: 0.0001)
        XCTAssertEqual(m.leanMassOrEstimate ?? 0, 60, accuracy: 0.0001)
        m.leanMass = 58.5
        XCTAssertEqual(m.leanMassOrEstimate, 58.5)   // the scale's own value wins
        XCTAssertNil(BodyMeasurement(date: day0, weight: 80).fatMass)
        XCTAssertNil(BodyMeasurement(date: day0, weight: 80).leanMassOrEstimate)
    }

    func testLatestSkipsDaysWithoutThatMetric() {
        let list = [BodyMeasurement(date: at(0, hour: 0), weight: 80, bodyFat: 0.2), BodyMeasurement(date: at(3, hour: 0), weight: 79)]
        XCTAssertEqual(list.latest(\.weight)?.value, 79)
        XCTAssertEqual(list.latest(\.bodyFat)?.value, 0.2)
        XCTAssertNil(list.latest(\.bmi))
    }

    func testChangeUsesTheOldestReadingInsideTheWindow() {
        let list = [0: 82.0, 20: 81.0, 40: 80.0, 50: 79.0].sorted { $0.key < $1.key }
            .map { BodyMeasurement(date: at($0.key, hour: 0), weight: $0.value) }
        let change = list.change(\.weight, over: 30)
        XCTAssertEqual(change?.delta ?? 0, -2, accuracy: 0.0001)   // 79 now vs. 81 on day 20
        XCTAssertEqual(change?.since, at(20, hour: 0))
        XCTAssertNil([list[0]].change(\.weight, over: 30))
        XCTAssertNil([BodyMeasurement]().change(\.weight, over: 30))
    }
}

final class BodyAgeBodyCompositionTests: XCTestCase {
    private let cal = Calendar.current
    private var day0: Date { cal.startOfDay(for: Date(timeIntervalSinceReferenceDate: 800_000_000)) }

    private func scores(_ profile: UserProfile) -> [DayScores] {
        let raws = (0..<30).map { i -> RawDay in
            var raw = RawDay(date: cal.date(byAdding: .day, value: i, to: day0)!)
            raw.hrv = 50; raw.restingHR = 55; raw.steps = 8000
            return raw
        }
        return ScoreEngine.score(raws, profile: profile)
    }

    private func body(fat: Double?, bmi: Double?, days: [Int] = [20, 25, 29]) -> [BodyMeasurement] {
        days.map { BodyMeasurement(date: cal.date(byAdding: .day, value: $0, to: day0)!, weight: 80, bodyFat: fat, bmi: bmi) }
    }

    private func factor(_ name: String, body: [BodyMeasurement], profile: UserProfile = UserProfile()) -> BodyAgeFactor? {
        ScoreEngine.bodyAge(days: scores(profile), profile: profile, body: body)?.factors.first { $0.name == name }
    }

    func testNoScaleDataLeavesBodyAgeUnchanged() {
        let profile = UserProfile(), days = scores(profile)
        XCTAssertEqual(ScoreEngine.bodyAge(days: days, profile: profile), ScoreEngine.bodyAge(days: days, profile: profile, body: []))
        XCTAssertNil(factor("Body Fat", body: []))
        XCTAssertNil(factor("BMI", body: []))
    }

    func testBodyFatAboveNormAddsYears() {
        // Default profile: male, 30 → norm 15 %.
        XCTAssertEqual(factor("Body Fat", body: body(fat: 0.23, bmi: 27))?.years ?? 0, 2, accuracy: 0.0001)
        XCTAssertEqual(factor("Body Fat", body: body(fat: 0.15, bmi: nil))?.years ?? 1, 0, accuracy: 0.0001)
        XCTAssertNil(factor("BMI", body: body(fat: 0.23, bmi: 27)))   // BMI is not counted on top of body fat
    }

    func testBodyFatFactorIsClamped() {
        XCTAssertEqual(factor("Body Fat", body: body(fat: 0.45, bmi: nil))?.years, 4)
        XCTAssertEqual(factor("Body Fat", body: body(fat: 0.05, bmi: nil))?.years, -1.5)
    }

    func testNormDependsOnSexAndAge() {
        XCTAssertEqual(ScoreEngine.bodyFatNorm(age: 30, sex: .male), 0.15, accuracy: 0.0001)
        XCTAssertEqual(ScoreEngine.bodyFatNorm(age: 30, sex: .female), 0.25, accuracy: 0.0001)
        XCTAssertEqual(ScoreEngine.bodyFatNorm(age: 60, sex: .male), 0.18, accuracy: 0.0001)
        XCTAssertEqual(ScoreEngine.bodyFatNorm(age: 95, sex: .male), 0.20, accuracy: 0.0001)
    }

    func testBMIIsTheFallbackWithoutBodyFat() {
        XCTAssertEqual(factor("BMI", body: body(fat: nil, bmi: 30))?.years ?? 0, 1.5, accuracy: 0.0001)
        XCTAssertEqual(factor("BMI", body: body(fat: nil, bmi: 22))?.years, -0.5)
        XCTAssertEqual(factor("BMI", body: body(fat: nil, bmi: 17.5))?.years ?? 0, 0.3, accuracy: 0.0001)
    }

    func testOnlyTheLastThirtyDaysOfReadingsCount() {
        var list = body(fat: 0.35, bmi: nil, days: [-60])      // an old reading, outside the window
        list += body(fat: 0.19, bmi: nil, days: [29])
        XCTAssertEqual(factor("Body Fat", body: list)?.years ?? 0, 1, accuracy: 0.0001)
    }
}

final class ScaleCSVTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = utc; return c }

    /// Same shape as a real export from the Tuya Smart app set to Portuguese.
    private let sample = """
    User Info
    Nickname,Sexo,Data de Nascimento,Height,Peso alvo
    Someone,Homem,1990-01-01,180cm,80kg

    Measurement Records
    Time,Peso,IMC,Índice de Gordura Corporal(%),Massa de Gordura,Índice de Gordura Corporal,Massa Muscular,Água(%),Massa Óssea,Teor Proteico(%),TMB(kcal),Índice de Gordura Visceral,Peso sem Gordura,Pontuação,Tipo Físico,Idade Metabólica
    2026-12-17 15:42:51,91.95kg,28.4,21.7,19.95,4.4,45.9,56.7,3.6,17.9,1925.1,9.0,72.0,81.4,3,36
    """

    func testParsesARealExport() throws {
        let records = try ScaleCSV.parse(sample, timeZone: utc)
        XCTAssertEqual(records.count, 1)
        let r = records[0]
        XCTAssertEqual(cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: r.time),
                       DateComponents(year: 2026, month: 12, day: 17, hour: 15, minute: 42, second: 51))
        XCTAssertEqual(r.weight, 91.95, accuracy: 0.0001)
        XCTAssertEqual(r.bmi ?? 0, 28.4, accuracy: 0.0001)
        XCTAssertEqual(r.bodyFat ?? 0, 0.217, accuracy: 0.0001)
        XCTAssertEqual(r.fatMass ?? 0, 19.95, accuracy: 0.0001)
        XCTAssertEqual(r.muscleMass ?? 0, 45.9, accuracy: 0.0001)
        XCTAssertEqual(r.water ?? 0, 0.567, accuracy: 0.0001)
        XCTAssertEqual(r.boneMass ?? 0, 3.6, accuracy: 0.0001)
        XCTAssertEqual(r.protein ?? 0, 0.179, accuracy: 0.0001)
        XCTAssertEqual(r.bmr ?? 0, 1925.1, accuracy: 0.0001)
        XCTAssertEqual(r.visceralFat ?? 0, 9, accuracy: 0.0001)
        XCTAssertEqual(r.leanMass ?? 0, 72, accuracy: 0.0001)
        XCTAssertEqual(r.score ?? 0, 81.4, accuracy: 0.0001)
        XCTAssertEqual(r.bodyType, 3)
        XCTAssertEqual(r.metabolicAge, 36)
    }

    func testHeaderLanguageAndLineEndingsDoNotMatter() throws {
        let english = "\u{FEFF}Measurement Records\r\nTime,Weight,BMI,a,b,c,d,e,f,g,h,i,j,k,l,m\r\n2026-01-02 07:00:00,80kg,24.7,20,16,4,38,55,3,18,1700,8,64,85,2,30\r\n2026-01-01 07:00:00,81kg,25,21,17,4,38,55,3,18,1700,8,64,85,2,30\r\n"
        let records = try ScaleCSV.parse(english, timeZone: utc)
        XCTAssertEqual(records.map(\.weight), [81, 80])   // sorted oldest first
    }

    func testPoundsAreConvertedIncludingTheUnitlessMasses() throws {
        let line = "2026-01-02 07:00:00,200lb,24.7,20,40,4,90,55,7,18,1700,8,160,85,2,30"
        let r = try ScaleCSV.parse(line, timeZone: utc)[0]
        XCTAssertEqual(r.weight, 90.718474, accuracy: 0.0001)
        XCTAssertEqual(r.fatMass ?? 0, 18.1436948, accuracy: 0.0001)
        XCTAssertEqual(r.muscleMass ?? 0, 40.8233133, accuracy: 0.0001)
        XCTAssertEqual(r.bodyFat ?? 0, 0.2, accuracy: 0.0001)   // percentages are not converted
    }

    func testWeightOnlyRowsKeepTheWeightAndDropTheZeros() throws {
        let line = "2026-01-02 07:00:00,80kg,24.7,0,0,0,0,0,0,0,0,0,0,0,0,0"
        let r = try ScaleCSV.parse(line, timeZone: utc)[0]
        XCTAssertEqual(r.weight, 80)
        XCTAssertNil(r.bodyFat)
        XCTAssertNil(r.muscleMass)
        XCTAssertNil(r.water)
    }

    func testRejectsFilesWithoutWeighIns() {
        XCTAssertThrowsError(try ScaleCSV.parse("", timeZone: utc))
        XCTAssertThrowsError(try ScaleCSV.parse("name,age\nSomeone,33\n", timeZone: utc))
        XCTAssertThrowsError(try ScaleCSV.parse("2026-01-02 07:00:00,80kg,24.7\n", timeZone: utc))            // too few columns
        XCTAssertThrowsError(try ScaleCSV.parse("2026-01-02 07:00:00,abc,1,1,1,1,1,1,1,1,1,1,1,1,1,1\n", timeZone: utc))
    }

    func testQuotedFields() {
        XCTAssertEqual(ScaleCSV.fields("a,\"b,c\",d"), ["a", "b,c", "d"])
    }

    func testMergeIsIdempotent() throws {
        let first = try ScaleCSV.parse(sample, timeZone: utc)
        let once = ScaleCSV.merge([], with: first)
        XCTAssertEqual(once.added, 1)
        let twice = ScaleCSV.merge(once.records, with: first)
        XCTAssertEqual(twice.added, 0)
        XCTAssertEqual(twice.records, once.records)
    }

    func testImportCompletesHealthReadings() throws {
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 800_000_000))
        let other = Calendar.current.date(byAdding: .day, value: -3, to: day)!
        let health = [BodyMeasurement(date: other, weight: 93, bodyFat: 0.22), BodyMeasurement(date: day, weight: 92, bodyFat: 0.22, bmi: 28)]
        let imported = [
            ScaleRecord(time: day.addingTimeInterval(7 * 3600), weight: 91.5, bodyFat: 0.21, muscleMass: 45, water: 0.56),
            ScaleRecord(time: day.addingTimeInterval(20 * 3600), weight: 92.4, muscleMass: 46),
        ]
        let merged = BodyMeasurement.merging(health: health, imported: imported)
        XCTAssertEqual(merged.count, 2)
        XCTAssertFalse(merged[0].isImported)
        XCTAssertNil(merged[0].muscleMass)
        XCTAssertTrue(merged[1].isImported)
        XCTAssertEqual(merged[1].weight, 92.4)       // the evening weigh-in is the last of the day
        XCTAssertEqual(merged[1].muscleMass, 46)
        XCTAssertNil(merged[1].water)                // not carried over from the morning reading
        XCTAssertEqual(merged[1].bodyFat, 0.22)      // the import had none, so Health's value stays
        XCTAssertEqual(merged[1].bmi, 28)
    }
}
