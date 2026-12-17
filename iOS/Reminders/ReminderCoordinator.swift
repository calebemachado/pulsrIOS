import Foundation
import HealthKit
import Observation
import UIKit
import UserNotifications

/// Keeps the pending local notifications in line with the journal and the weigh-ins, owns the
/// reminder settings, the notification permission and the Health background-delivery observer.
@MainActor
@Observable
final class ReminderCoordinator: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderCoordinator()

    /// A request, from a tapped notification, to show something in the UI.
    struct OpenRequest: Equatable {
        enum Target { case journalToday, journalYesterday }
        var target: Target
        var id = UUID()
    }

    var journalEvening: Bool { didSet { settingChanged("journalEvening", journalEvening, oldValue) } }
    var journalMorning: Bool { didSet { settingChanged("journalMorning", journalMorning, oldValue) } }
    var weighIn: Bool { didSet { settingChanged("weighIn", weighIn, oldValue) } }
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    var openRequest: OpenRequest?

    @ObservationIgnored private weak var store: MetricsStore?
    @ObservationIgnored private weak var journal: JournalStore?
    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private var observer: HKObserverQuery?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var refreshQueued = false
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []

    private static let ledgerKey = "pulsr.reminders.weighInLedger"
    private static func defaultsKey(_ name: String) -> String { "pulsr.reminders.\(name)" }
    private static func flag(_ name: String) -> Bool {
        UserDefaults.standard.object(forKey: defaultsKey(name)) as? Bool ?? true
    }

    private override init() {
        journalEvening = Self.flag("journalEvening")
        journalMorning = Self.flag("journalMorning")
        weighIn = Self.flag("weighIn")
        super.init()
    }

    var settings: ReminderSettings {
        ReminderSettings(journalEvening: journalEvening, journalMorning: journalMorning, weighIn: weighIn)
    }

    var notificationsBlocked: Bool { authorization == .denied }

    /// Call once from the app's init: the delegate and the Health observer must exist on every launch.
    func start() {
        guard !started else { return }
        started = true
        UNUserNotificationCenter.current().delegate = self
        registerHealthObserver()
    }

    func attach(store: MetricsStore, journal: JournalStore) {
        self.store = store
        self.journal = journal
    }

    /// Re-plans the reminders. Calls made while a refresh is already waiting to run are merged.
    func refresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        Task {
            await exclusive {
                refreshQueued = false
                await performRefresh(fromDisk: false)
            }
        }
    }

    func openSystemSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
    }

    private func settingChanged(_ name: String, _ value: Bool, _ old: Bool) {
        guard value != old else { return }
        UserDefaults.standard.set(value, forKey: Self.defaultsKey(name))
        refresh()
    }

    // MARK: Persisted state, readable without the stores (Health may launch the app in the background)

    private static var persistedOnboarded: Bool { UserDefaults.standard.bool(forKey: "pulsr.onboarded") }
    private static var persistedIsDemo: Bool {
        if ProcessInfo.processInfo.arguments.contains("-demo") { return true }
        let raw = UserDefaults.standard.string(forKey: "pulsr.source")
        return (raw ?? (HealthKitSource.isAvailable ? "health" : "demo")) == "demo"
    }

    private var ledger: WeighInLedger {
        get {
            UserDefaults.standard.data(forKey: Self.ledgerKey).flatMap { try? JSONDecoder().decode(WeighInLedger.self, from: $0) } ?? WeighInLedger()
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.ledgerKey) }
    }

    // MARK: Scheduling

    private func exclusive(_ work: () async -> Void) async {
        if busy { await withCheckedContinuation { waiters.append($0) } } else { busy = true }
        await work()
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    private func performRefresh(fromDisk: Bool) async {
        registerHealthObserver()
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        guard Self.persistedOnboarded else { authorization = status; return }

        // The system asks only once; after that the status is final and this is skipped.
        if status == .notDetermined, settings.anyEnabled {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            status = await center.notificationSettings().authorizationStatus
        }
        authorization = status

        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(ReminderPlanner.idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        guard [.authorized, .provisional, .ephemeral].contains(status) else { return }

        let cal = Calendar.current
        let now = Date()
        var ledger = self.ledger
        ledger.settle(now: now)

        let inputs = await gatherInputs(fromDisk: fromDisk)
        let plan = ReminderPlanner.plan(
            now: now, calendar: cal, settings: settings, answeredDays: inputs.answeredDays,
            latestWeighIn: inputs.latestWeighIn, isDemo: inputs.isDemo, weighInReminded: ledger.remindedByTier)

        for reminder in plan {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            content.userInfo = ["kind": reminder.kind.rawValue]
            let parts = cal.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
            let request = UNNotificationRequest(
                identifier: reminder.id, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
            try? await center.add(request)
        }
        ledger.record(plan)
        self.ledger = ledger
    }

    private struct Inputs {
        var answeredDays: Set<String>
        var latestWeighIn: Date?
        var isDemo: Bool
    }

    /// From the live stores when they are loaded, otherwise straight from the files and Health.
    private func gatherInputs(fromDisk: Bool) async -> Inputs {
        if !fromDisk, let store, let journal, store.loadedAt != nil {
            let health = store.body.last(where: { $0.weight != nil })?.date
            return Inputs(
                answeredDays: ReminderPlanner.answeredDays(in: journal.entries),
                latestWeighIn: ReminderPlanner.latestWeighIn(health: health, imported: store.scaleRecords.map(\.time)),
                isDemo: store.source == .demo)
        }
        let isDemo = Self.persistedIsDemo
        let entries = JournalStore().entries
        let health = isDemo ? nil : await latestHealthWeight()
        return Inputs(
            answeredDays: ReminderPlanner.answeredDays(in: entries),
            latestWeighIn: ReminderPlanner.latestWeighIn(health: health, imported: ScaleImportFile.load().map(\.time)),
            isDemo: isDemo)
    }

    // MARK: Health background delivery

    private func latestHealthWeight() async -> Date? {
        guard HealthKitSource.isAvailable else { return nil }
        // Same horizon as the body history the app loads, so both paths agree.
        let start = Calendar.current.date(byAdding: .day, value: -180, to: .now)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyMass), predicate: HKQuery.predicateForSamples(withStart: start, end: nil, options: []))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
        return (try? await descriptor.result(for: healthStore))?.first?.startDate
    }

    /// Registered on every launch so Health can wake the app when a new weight is saved. Read-only.
    private func registerHealthObserver() {
        guard observer == nil, Self.persistedOnboarded, !Self.persistedIsDemo, HealthKitSource.isAvailable else { return }
        let type = HKQuantityType(.bodyMass)
        let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
            guard error == nil else { completion(); return }
            Task { @MainActor in
                await ReminderCoordinator.shared.exclusive {
                    await ReminderCoordinator.shared.performRefresh(fromDisk: true)
                }
                completion()
            }
        }
        healthStore.execute(query)
        healthStore.enableBackgroundDelivery(for: type, frequency: .immediate) { _, _ in }
        observer = query
    }

    // MARK: Notification delegate

    /// Weigh-in reminders show as a banner even while the app is open; journal ones stay quiet there.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let kind = notification.request.content.userInfo["kind"] as? String
        return kind == PlannedReminder.Kind.weighIn.rawValue ? [.banner, .list, .sound] : []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let kind = response.notification.request.content.userInfo["kind"] as? String
        await MainActor.run {
            switch kind {
            case PlannedReminder.Kind.journalEvening.rawValue: openRequest = OpenRequest(target: .journalToday)
            case PlannedReminder.Kind.journalMorning.rawValue: openRequest = OpenRequest(target: .journalYesterday)
            default: break
            }
        }
    }
}
