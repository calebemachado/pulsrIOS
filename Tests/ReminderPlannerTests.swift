import XCTest
@testable import Pulsr

final class ReminderPlannerTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    private func key(_ y: Int, _ m: Int, _ d: Int) -> String { ReminderPlanner.journalKey(date(y, m, d), calendar: cal) }

    private func plan(now: Date, settings: ReminderSettings = .init(), answered: Set<String> = [], latest: Date? = nil,
                      demo: Bool = false, reminded: [WeighInTier: Date] = [:]) -> [PlannedReminder] {
        ReminderPlanner.plan(now: now, calendar: cal, settings: settings, answeredDays: answered, latestWeighIn: latest,
                             isDemo: demo, weighInReminded: reminded)
    }
    private func ids(_ r: [PlannedReminder], _ kind: PlannedReminder.Kind) -> [String] { r.filter { $0.kind == kind }.map(\.id) }
    private func fires(_ r: [PlannedReminder], _ id: String) -> Date? { r.first { $0.id == id }?.fireDate }

    // MARK: Journal

    func testMorningOnEmptyDayPlansEveningTodayAndMorningTomorrow() {
        let r = plan(now: date(2026, 12, 17, 9))
        XCTAssertEqual(fires(r, "pulsr.reminder.journal.evening.2026-12-17"), date(2026, 12, 17, 22))
        XCTAssertEqual(fires(r, "pulsr.reminder.journal.morning.2026-12-16"), date(2026, 12, 17, 11), "yesterday's reminder today at 11:00")
        XCTAssertEqual(fires(r, "pulsr.reminder.journal.morning.2026-12-17"), date(2026, 12, 18, 11))
    }

    func testPassedTimesTodayAreSkipped() {
        let afterEleven = plan(now: date(2026, 12, 17, 11, 30))
        XCTAssertNil(fires(afterEleven, "pulsr.reminder.journal.morning.2026-12-16"))
        XCTAssertNotNil(fires(afterEleven, "pulsr.reminder.journal.evening.2026-12-17"))
        let afterTen = plan(now: date(2026, 12, 17, 22, 0))
        XCTAssertNil(fires(afterTen, "pulsr.reminder.journal.evening.2026-12-17"), "22:00 exactly is not in the future")
        XCTAssertNotNil(fires(afterTen, "pulsr.reminder.journal.evening.2026-12-18"))
    }

    func testSevenDayHorizon() {
        let r = plan(now: date(2026, 12, 17, 9))
        XCTAssertEqual(ids(r, .journalEvening).count, 7)
        XCTAssertEqual(ids(r, .journalMorning).count, 7)
        XCTAssertNotNil(fires(r, "pulsr.reminder.journal.evening.2026-12-23"))
        XCTAssertNil(fires(r, "pulsr.reminder.journal.evening.2026-12-24"))
        XCTAssertEqual(fires(r, "pulsr.reminder.journal.morning.2026-12-22"), date(2026, 12, 23, 11))
        XCTAssertNil(fires(r, "pulsr.reminder.journal.morning.2026-12-23"))
        XCTAssertTrue(r.allSatisfy { $0.fireDate <= date(2026, 12, 23, 23, 59) })
    }

    func testAnsweringADayRemovesBothItsReminders() {
        let r = plan(now: date(2026, 12, 17, 9), answered: [key(2026, 12, 17)])
        XCTAssertNil(fires(r, "pulsr.reminder.journal.evening.2026-12-17"))
        XCTAssertNil(fires(r, "pulsr.reminder.journal.morning.2026-12-17"))
        XCTAssertNotNil(fires(r, "pulsr.reminder.journal.morning.2026-12-16"), "other days are untouched")
        XCTAssertNotNil(fires(r, "pulsr.reminder.journal.evening.2026-12-18"))
        let yesterday = plan(now: date(2026, 12, 17, 9), answered: [key(2026, 12, 16)])
        XCTAssertNil(fires(yesterday, "pulsr.reminder.journal.morning.2026-12-16"))
    }

    func testClearingAnswersBringsRemindersBack() {
        let entries: [String: [String: Bool]] = ["2026-12-17": ["alcohol": true]]
        XCTAssertEqual(ReminderPlanner.answeredDays(in: entries), ["2026-12-17"])
        let cleared: [String: [String: Bool]] = ["2026-12-17": [:]]
        XCTAssertTrue(ReminderPlanner.answeredDays(in: cleared).isEmpty)
        let r = plan(now: date(2026, 12, 17, 9), answered: ReminderPlanner.answeredDays(in: cleared))
        XCTAssertNotNil(fires(r, "pulsr.reminder.journal.evening.2026-12-17"))
    }

    @MainActor
    func testJournalKeyMatchesJournalStore() {
        let now = Date()
        XCTAssertEqual(ReminderPlanner.journalKey(now, calendar: .current), JournalStore.key(now))
    }

    func testJournalTogglesAreIndependent() {
        let now = date(2026, 12, 17, 9)
        let noEvening = plan(now: now, settings: .init(journalEvening: false))
        XCTAssertTrue(ids(noEvening, .journalEvening).isEmpty)
        XCTAssertFalse(ids(noEvening, .journalMorning).isEmpty)
        let noMorning = plan(now: now, settings: .init(journalMorning: false))
        XCTAssertTrue(ids(noMorning, .journalMorning).isEmpty)
        XCTAssertFalse(ids(noMorning, .journalEvening).isEmpty)
    }

    func testAllTogglesOffPlansNothing() {
        let r = plan(now: date(2026, 12, 17, 9), settings: .init(journalEvening: false, journalMorning: false, weighIn: false),
                     latest: date(2026, 12, 1))
        XCTAssertTrue(r.isEmpty)
    }

    // MARK: Weigh-in

    private func weighIns(_ r: [PlannedReminder]) -> [PlannedReminder] { r.filter { $0.kind == .weighIn } }

    func testNoWeighInEverPlansNothing() {
        XCTAssertTrue(weighIns(plan(now: date(2026, 12, 17, 9), latest: nil)).isEmpty)
    }

    func testDemoPlansNoWeighIn() {
        XCTAssertTrue(weighIns(plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 16, 7), demo: true)).isEmpty)
    }

    func testWeighInToggleOff() {
        let r = plan(now: date(2026, 12, 17, 9), settings: .init(weighIn: false), latest: date(2026, 12, 16, 7))
        XCTAssertTrue(weighIns(r).isEmpty)
    }

    func testThreeAndSevenDayDates() {
        let r = weighIns(plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 16, 19, 30)))
        XCTAssertEqual(fires(r, "pulsr.reminder.weighin.3"), date(2026, 12, 19, 8))
        XCTAssertEqual(fires(r, "pulsr.reminder.weighin.7"), date(2026, 12, 23, 8))
        XCTAssertEqual(r.count, 2)
    }

    func testWeighInTodayStillWaitsThreeDays() {
        let r = weighIns(plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 17, 7)))
        XCTAssertEqual(fires(r, "pulsr.reminder.weighin.3"), date(2026, 12, 20, 8))
        XCTAssertEqual(fires(r, "pulsr.reminder.weighin.7"), date(2026, 12, 24, 8))
    }

    func testThreeDayOverdueSchedulesNextMorning() {
        // Last weigh-in 4 days ago: the 3-day reminder was due yesterday morning.
        let beforeEight = weighIns(plan(now: date(2026, 12, 17, 6), latest: date(2026, 12, 13, 9)))
        XCTAssertEqual(fires(beforeEight, "pulsr.reminder.weighin.3"), date(2026, 12, 17, 8))
        let afterEight = weighIns(plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 13, 9)))
        XCTAssertEqual(fires(afterEight, "pulsr.reminder.weighin.3"), date(2026, 12, 18, 8))
        XCTAssertEqual(fires(afterEight, "pulsr.reminder.weighin.7"), date(2026, 12, 20, 8))
        XCTAssertEqual(afterEight.first { $0.tier == .threeDays }?.body.isEmpty, false)
    }

    func testAlreadyShownReminderIsNotRepeated() {
        let latestDay = cal.startOfDay(for: date(2026, 12, 13))
        let r = weighIns(plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 13, 9), reminded: [.threeDays: latestDay]))
        XCTAssertNil(fires(r, "pulsr.reminder.weighin.3"))
        XCTAssertNotNil(fires(r, "pulsr.reminder.weighin.7"))
    }

    func testReminderShownForAnOlderWeighInDoesNotBlockTheNewOne() {
        let old = cal.startOfDay(for: date(2026, 12, 1))
        let r = weighIns(plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 16, 9), reminded: [.threeDays: old, .sevenDays: old]))
        XCTAssertEqual(r.count, 2)
    }

    func testSevenDayOverdueSupersedesThreeDay() {
        let r = weighIns(plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 8, 9)))
        XCTAssertNil(fires(r, "pulsr.reminder.weighin.3"))
        XCTAssertEqual(fires(r, "pulsr.reminder.weighin.7"), date(2026, 12, 18, 8))
        XCTAssertEqual(r.first?.body.contains("10"), true, "10 days at the time it fires")
    }

    func testThreeDayCatchUpAfterSevenShownIsNotRepeated() {
        let day = cal.startOfDay(for: date(2026, 12, 8))
        let r = weighIns(plan(now: date(2026, 12, 19, 9), latest: date(2026, 12, 8, 9), reminded: [.sevenDays: day]))
        XCTAssertTrue(r.isEmpty, "3-day was superseded and 7-day was shown: no nagging")
    }

    func testLatestWeighInIsTheNewestOfHealthAndImports() {
        let a = date(2026, 12, 10), b = date(2026, 12, 14, 8), c = date(2026, 12, 12)
        XCTAssertEqual(ReminderPlanner.latestWeighIn(health: a, imported: [c, b]), b)
        XCTAssertEqual(ReminderPlanner.latestWeighIn(health: b, imported: [a]), b)
        XCTAssertEqual(ReminderPlanner.latestWeighIn(health: nil, imported: [c]), c)
        XCTAssertNil(ReminderPlanner.latestWeighIn(health: nil, imported: []))
    }

    func testFutureWeighInIsTreatedAsNow() {
        let r = weighIns(plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 25)))
        XCTAssertEqual(fires(r, "pulsr.reminder.weighin.3"), date(2026, 12, 20, 8))
    }

    // MARK: Ledger and uniqueness

    func testLedgerMarksScheduledRemindersShownOnceTheirTimePasses() {
        var ledger = WeighInLedger()
        let r = plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 13, 9))
        ledger.record(r)
        ledger.settle(now: date(2026, 12, 17, 10))
        XCTAssertTrue(ledger.remindedByTier.isEmpty, "not fired yet")
        ledger.settle(now: date(2026, 12, 18, 8, 1))
        XCTAssertEqual(ledger.remindedByTier[.threeDays], cal.startOfDay(for: date(2026, 12, 13)))
        XCTAssertNil(ledger.remindedByTier[.sevenDays])
        // The next plan no longer repeats the 3-day reminder.
        let next = plan(now: date(2026, 12, 18, 9), latest: date(2026, 12, 13, 9), reminded: ledger.remindedByTier)
        XCTAssertTrue(ids(next, .weighIn) == ["pulsr.reminder.weighin.7"])
    }

    func testLedgerSurvivesEncoding() throws {
        var ledger = WeighInLedger()
        ledger.record(plan(now: date(2026, 12, 17, 9), latest: date(2026, 12, 16)))
        let decoded = try JSONDecoder().decode(WeighInLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(decoded, ledger)
    }

    func testNoDuplicateIdentifiersAndAllInTheFuture() {
        let now = date(2026, 12, 17, 6)
        let r = plan(now: now, latest: date(2026, 12, 5))
        XCTAssertEqual(Set(r.map(\.id)).count, r.count)
        XCTAssertTrue(r.allSatisfy { $0.fireDate > now })
        XCTAssertTrue(r.allSatisfy { $0.id.hasPrefix(ReminderPlanner.idPrefix) })
        XCTAssertTrue(r.allSatisfy { !$0.title.isEmpty && !$0.body.isEmpty })
        XCTAssertLessThan(r.count, 64, "iOS keeps at most 64 pending notifications")
    }
}
