import Foundation
import Observation

@MainActor
@Observable
final class MetricsStore {
    enum Source: String { case health, demo }

    private(set) var days: [DayScores] = []
    private(set) var bodyAge: BodyAgeResult?
    /// Scale readings (weight, body fat…) from Apple Health, oldest first. iPhone only.
    private(set) var body: [BodyMeasurement] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    var selectedIndex = 0

    var profile: UserProfile {
        didSet {
            guard profile != oldValue else { return }
            profile.save()
            rescore()
            #if os(iOS)
            ProfileSync.shared.send(profile)
            #endif
        }
    }

    var source: Source {
        didSet {
            UserDefaults.standard.set(source.rawValue, forKey: "pulsr.source")
            Task { await load() }
        }
    }

    var hasOnboarded: Bool {
        didSet { UserDefaults.standard.set(hasOnboarded, forKey: "pulsr.onboarded") }
    }

    private var rawDays: [RawDay] = []
    private let historyDays: Int
    private let detailedDays: Int
    private let bodyHistoryDays = 180

    /// `detailedDays` covers the longest window that needs strain (30-day Trends, Body Age).
    init(historyDays: Int = 60, detailedDays: Int = 30) {
        self.historyDays = historyDays
        self.detailedDays = detailedDays
        profile = UserProfile.load()
        let defaultSource: Source = HealthKitSource.isAvailable ? .health : .demo
        source = Source(rawValue: UserDefaults.standard.string(forKey: "pulsr.source") ?? "") ?? defaultSource
        // `-demo` launch argument: screenshots and the Simulator, which has no Health data.
        if ProcessInfo.processInfo.arguments.contains("-demo") { source = .demo }
        hasOnboarded = UserDefaults.standard.bool(forKey: "pulsr.onboarded")

        // The phone owns the profile (sleep goal, max heart rate…) and pushes it to the watch,
        // so both devices score with the same settings.
        #if os(watchOS)
        ProfileSync.shared.onReceive = { [weak self] profile in self?.profile = profile }
        #endif
        ProfileSync.shared.activate()
        #if os(iOS)
        ProfileSync.shared.send(profile)
        #endif
    }

    private var dataSource: HealthDataSource {
        source == .health && HealthKitSource.isAvailable ? HealthKitSource() : DemoSource()
    }

    var selected: DayScores? { days.indices.contains(selectedIndex) ? days[selectedIndex] : nil }
    var today: DayScores? { days.last }
    var isToday: Bool { selectedIndex == days.count - 1 }

    /// Days before the selected one, newest last (used for trends relative to the selection).
    func window(_ count: Int) -> [DayScores] {
        guard !days.isEmpty else { return [] }
        let end = min(selectedIndex, days.count - 1)
        return Array(days[max(0, end - count + 1)...end])
    }

    func connect() async {
        do {
            try await dataSource.requestAuthorization()
            // Health only seeds the profile. Once one exists (edited in Settings, or synced from
            // the phone) it is not overwritten, so reconnecting never undoes the user's choices.
            if !UserProfile.hasSaved {
                let hints = dataSource.profileHints()
                var seeded = profile
                if let age = hints.age { seeded.age = age }
                if let sex = hints.sex { seeded.sex = sex }
                profile = seeded
                profile.save()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        await load()
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            // Keep the day the user is looking at across refreshes; only follow "today" if they were on it.
            let previous = days.isEmpty || isToday ? nil : selected?.date
            #if os(iOS)
            // Health only asks about types it has not asked about before, so this is silent unless
            // an update added new ones (for example the body measurements).
            if source == .health, hasOnboarded { try? await dataSource.requestAuthorization() }
            #endif
            rawDays = try await dataSource.loadDays(count: historyDays, detailedDays: detailedDays)
            errorMessage = nil
            #if os(iOS)
            body = (try? await dataSource.loadBody(days: bodyHistoryDays)) ?? []
            #endif
            rescore()
            selectedIndex = previous.flatMap { date in days.firstIndex { $0.date == date } } ?? max(days.count - 1, 0)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rescore() {
        guard !rawDays.isEmpty else { return }
        days = ScoreEngine.score(rawDays, profile: profile)
        bodyAge = ScoreEngine.bodyAge(days: days, profile: profile, body: body)
        selectedIndex = min(selectedIndex, max(days.count - 1, 0))
    }

    func step(_ delta: Int) {
        selectedIndex = (selectedIndex + delta).clamped(0, max(days.count - 1, 0))
    }
}
