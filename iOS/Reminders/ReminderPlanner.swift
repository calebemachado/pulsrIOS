import Foundation

/// Which reminders the user wants. Times are fixed: 22:00, 11:00 and 08:00.
struct ReminderSettings: Equatable {
    var journalEvening = true
    var journalMorning = true
    var weighIn = true

    var anyEnabled: Bool { journalEvening || journalMorning || weighIn }
}

enum WeighInTier: Int, CaseIterable {
    case threeDays = 3, sevenDays = 7
}

/// One local notification that should be pending, with everything needed to schedule it.
struct PlannedReminder: Equatable, Identifiable {
    enum Kind: String { case journalEvening, journalMorning, weighIn }

    var id: String
    var kind: Kind
    var fireDate: Date
    var title: String
    var body: String
    /// Journal reminders: the day to log. Weigh-in reminders: nil.
    var day: Date?
    /// Weigh-in reminders: which tier this is and the day of the weigh-in it is about.
    var tier: WeighInTier?
    var weighInDay: Date?
}

/// Decides which reminders should be pending. Local notifications cannot check anything when they
/// fire, so the app replaces them with this list whenever the underlying state changes.
enum ReminderPlanner {
    static let idPrefix = "pulsr.reminder."
    /// Journal reminders are planned this many days ahead, so they still fire if the app stays closed.
    static let horizonDays = 7
    static let eveningHour = 22, morningHour = 11, weighInHour = 8

    /// - Parameters:
    ///   - answeredDays: `JournalStore.key` values of the days with at least one answer.
    ///   - latestWeighIn: the most recent weigh-in from Health or a CSV import, if any.
    ///   - weighInReminded: per tier, the weigh-in day that tier's reminder was already shown for.
    static func plan(now: Date, calendar cal: Calendar, settings: ReminderSettings, answeredDays: Set<String>,
                     latestWeighIn: Date?, isDemo: Bool = false,
                     weighInReminded: [WeighInTier: Date] = [:]) -> [PlannedReminder] {
        var out: [PlannedReminder] = []
        let today = cal.startOfDay(for: now)

        func day(_ offset: Int, from base: Date) -> Date? { cal.date(byAdding: .day, value: offset, to: base) }
        func at(_ hour: Int, on day: Date) -> Date? { cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) }

        // 22:00 on day D asks for D's journal, 11:00 on D + 1 asks for D's journal again.
        for offset in -1..<horizonDays {
            guard let d = day(offset, from: today), let next = day(1, from: d) else { continue }
            let key = journalKey(d, calendar: cal)
            if answeredDays.contains(key) { continue }
            if settings.journalEvening, offset >= 0, let fire = at(eveningHour, on: d), fire > now {
                out.append(PlannedReminder(
                    id: "\(idPrefix)journal.evening.\(key)", kind: .journalEvening, fireDate: fire,
                    title: L("Time for your journal"), body: L("Take a moment to log how today went."), day: d))
            }
            if settings.journalMorning, offset < horizonDays - 1, let fire = at(morningHour, on: next), fire > now {
                out.append(PlannedReminder(
                    id: "\(idPrefix)journal.morning.\(key)", kind: .journalMorning, fireDate: fire,
                    title: L("Yesterday's journal is empty"), body: L("Log what you did yesterday to keep your insights accurate."), day: d))
            }
        }

        if settings.weighIn, !isDemo, let latest = latestWeighIn {
            let latestDay = cal.startOfDay(for: min(latest, now))
            func due(_ tier: WeighInTier) -> Date? { day(tier.rawValue, from: latestDay).flatMap { at(weighInHour, on: $0) } }
            guard let due3 = due(.threeDays), let due7 = due(.sevenDays) else { return out.sorted { $0.fireDate < $1.fireDate } }
            let nextMorning: Date? = {
                guard let t = at(weighInHour, on: today) else { return nil }
                return t > now ? t : day(1, from: today).flatMap { at(weighInHour, on: $0) }
            }()
            for tier in WeighInTier.allCases {
                if let shown = weighInReminded[tier], cal.isDate(shown, inSameDayAs: latestDay) { continue }
                let dueDate = tier == .threeDays ? due3 : due7
                let fire: Date?
                if dueDate > now {
                    fire = dueDate
                } else if tier == .threeDays && now >= due7 {
                    fire = nil   // the 7-day reminder supersedes a 3-day one that was never shown
                } else {
                    fire = nextMorning
                }
                guard let fire else { continue }
                let days = cal.dateComponents([.day], from: latestDay, to: cal.startOfDay(for: fire)).day ?? tier.rawValue
                out.append(PlannedReminder(
                    id: "\(idPrefix)weighin.\(tier.rawValue)", kind: .weighIn, fireDate: fire,
                    title: L("Time to weigh in"), body: L("It has been %@ days since your last weigh-in.", "\(days)"),
                    day: nil, tier: tier, weighInDay: latestDay))
            }
        }
        return out.sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }

    /// Same format as `JournalStore.key`, for any calendar.
    static func journalKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The days of a journal that have at least one answer.
    static func answeredDays(in entries: [String: [String: Bool]]) -> Set<String> {
        Set(entries.filter { !$0.value.isEmpty }.keys)
    }

    /// The newest of the Health weigh-in and the CSV imports.
    static func latestWeighIn(health: Date?, imported: [Date]) -> Date? {
        ([health] + imported.map { Optional($0) }).compactMap { $0 }.max()
    }
}

/// Remembers which weigh-in each tier's reminder was already shown for, so a late reminder is not
/// repeated every morning. A reminder counts as shown once its fire date has passed.
struct WeighInLedger: Codable, Equatable {
    struct Entry: Codable, Equatable { var weighInDay: Date; var fireDate: Date }

    var reminded: [Int: Date] = [:]
    var scheduled: [Int: Entry] = [:]

    mutating func settle(now: Date) {
        for (tier, entry) in scheduled where entry.fireDate <= now {
            reminded[tier] = entry.weighInDay
            scheduled[tier] = nil
        }
    }

    /// Replaces what is scheduled with the weigh-in reminders of a freshly applied plan.
    mutating func record(_ plan: [PlannedReminder]) {
        scheduled = [:]
        for r in plan where r.kind == .weighIn {
            if let tier = r.tier, let day = r.weighInDay { scheduled[tier.rawValue] = Entry(weighInDay: day, fireDate: r.fireDate) }
        }
    }

    var remindedByTier: [WeighInTier: Date] {
        Dictionary(uniqueKeysWithValues: reminded.compactMap { key, value in WeighInTier(rawValue: key).map { ($0, value) } })
    }
}
