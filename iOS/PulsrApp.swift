import SwiftUI

@main
struct PulsrApp: App {
    @State private var store = MetricsStore()
    @State private var journal = JournalStore()
    /// Owns the gym store and the rest timer, shared with the Live Activity buttons.
    private let live = GymActivityController.shared
    @State private var coach = Coach()
    @Environment(\.scenePhase) private var scenePhase
    private let reminders = ReminderCoordinator.shared

    init() {
        // Early on every launch: the notification delegate and the Health observer must exist before
        // the system delivers anything.
        ReminderCoordinator.shared.start()
        // Ends an activity left from a session that is no longer in progress, starts one for today's.
        GymActivityController.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(journal)
                .environment(live.gym)
                .environment(live)
                .environment(coach)
                .environment(reminders)
                .task {
                    reminders.attach(store: store, journal: journal)
                    // Keeps the Home Screen widget's snapshot in step with the stores.
                    WidgetRefresher.shared.attach(store: store, journal: journal, gym: live.gym)
                    if store.hasOnboarded { await store.load() }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { WidgetRefresher.shared.flush() }
                    if phase == .active { live.sync() }   // Live Activities may have been turned on or off in Settings
                    if phase == .active, store.hasOnboarded {
                        reminders.refresh()
                        Task { await store.load() }
                    }
                }
        }
    }
}

enum Route: Hashable {
    case recovery, sleep, strain, stress, bodyAge, healthMonitor, journalInsights, body
    case gymSession(UUID)
}

enum AppTab: Hashable { case today, trends, training, journal, coach }

struct RootView: View {
    @Environment(MetricsStore.self) private var store
    @Environment(JournalStore.self) private var journal
    @Environment(GymStore.self) private var gym
    @Environment(ReminderCoordinator.self) private var reminders
    @Environment(GymActivityController.self) private var live
    @State private var tab: AppTab = .today
    /// The Today tab's stack, so a widget link can open a detail screen (Body, Sleep…).
    @State private var todayPath = NavigationPath()
    @State private var importMessage: String?

    var body: some View {
        content
            // A CSV shared to Pulsr from the scale's app ("Open in Pulsr").
            .onOpenURL { url in
                // Tapping the workout's Live Activity opens its session in the Training tab.
                if let id = GymActivityLink.sessionID(from: url) {
                    tab = .training
                    live.openRequest = id
                    return
                }
                // A tap on the Home Screen widget.
                if let link = WidgetLink(url: url) {
                    open(link)
                    return
                }
                guard url.isFileURL else { return }
                importMessage = store.importScaleCSV(from: url)
            }
            // The watch workout usually reaches Health after the session was logged, so try again on
            // every load and whenever a session arrives from the watch.
            .onChange(of: store.loadedAt) { relink() }
            .onChange(of: gym.receivedFromWatch) { relink() }
            // Local reminders depend on the journal and the weigh-ins, so re-plan when either changes.
            .onChange(of: journal.entries) { reminders.refresh() }
            .onChange(of: store.loadedAt) { reminders.refresh() }
            .onChange(of: store.body) { reminders.refresh() }
            .onChange(of: store.scaleRecords) { reminders.refresh() }
            .onChange(of: store.source) { reminders.refresh() }
            .onChange(of: store.hasOnboarded) { reminders.refresh() }
            // A tapped journal reminder opens the Journal tab. After a cold start the days are not loaded
            // yet, so the request waits for the first load.
            .onChange(of: reminders.openRequest) { openFromReminder() }
            .onChange(of: store.loadedAt) { openFromReminder() }
            .onAppear { openFromReminder() }
            .alert("Scale import", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importMessage ?? "")
            }
    }

    private func relink() {
        guard !store.days.isEmpty else { return }
        gym.relink(days: store.days, isDemo: store.source == .demo)
    }

    private func open(_ link: WidgetLink) {
        guard store.hasOnboarded else { return }
        switch link {
        case .journal:
            // Same path as a tapped journal reminder, which also waits for the first load after a cold start.
            reminders.openRequest = ReminderCoordinator.OpenRequest(target: .journalToday)
        case .training:
            tab = .training
        case .today, .recovery, .strain, .sleep, .body:
            tab = .today
            if !store.days.isEmpty { store.selectedIndex = store.days.count - 1 }
            var path = NavigationPath()
            switch link {
            case .recovery: path.append(Route.recovery)
            case .strain: path.append(Route.strain)
            case .sleep: path.append(Route.sleep)
            case .body: path.append(Route.body)
            default: break
            }
            todayPath = path
        }
    }

    private func openFromReminder() {
        guard store.hasOnboarded, let request = reminders.openRequest else { return }
        tab = .journal
        guard !store.days.isEmpty else { return }
        store.selectedIndex = request.target == .journalYesterday ? max(store.days.count - 2, 0) : store.days.count - 1
        reminders.openRequest = nil
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        if let family = WidgetGalleryView.requestedFamily {
            WidgetGalleryView(family: family)
        } else {
            app
        }
        #else
        app
        #endif
    }

    @ViewBuilder private var app: some View {
        if store.hasOnboarded {
            TabView(selection: $tab) {
                Tab("Today", systemImage: "circle.circle", value: AppTab.today) { NavigationStack(path: $todayPath) { TodayView().routes() } }
                Tab("Trends", systemImage: "chart.xyaxis.line", value: AppTab.trends) { NavigationStack { TrendsView().routes() } }
                Tab("Training", systemImage: "dumbbell", value: AppTab.training) { NavigationStack { TrainingView().routes() } }
                Tab("Journal", systemImage: "book.closed", value: AppTab.journal) { NavigationStack { JournalView().routes() } }
                Tab("Coach", systemImage: "sparkles", value: AppTab.coach) { NavigationStack { CoachView() } }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .tint(.primary)
        } else {
            OnboardingView()
        }
    }
}

extension View {
    func routes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .recovery: RecoveryDetailView()
            case .sleep: SleepDetailView()
            case .strain: StrainDetailView()
            case .stress: StressView()
            case .bodyAge: BodyAgeView()
            case .healthMonitor: HealthMonitorView()
            case .journalInsights: JournalInsightsView()
            case .body: BodyView()
            case .gymSession(let id): GymSessionDetailView(sessionID: id)
            }
        }
    }
}
