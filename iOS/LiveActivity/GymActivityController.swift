import ActivityKit
import Foundation
import Observation

/// Owns the gym store and the rest countdown for the whole app, so the logging screen and the Live
/// Activity buttons (App Intents running in the app's process) drive the same session and the same
/// rest. Keeps one Live Activity in step with today's session in progress.
@MainActor
@Observable
final class GymActivityController {
    static let shared = GymActivityController()
    static let enabledKey = "gym.liveActivity"
    /// How long "Go" stays on after a rest ends before the island goes back to the set.
    static let goDuration: TimeInterval = 4
    /// How long the summary stays on the Lock Screen after the session is finished.
    static let summaryDismissal: TimeInterval = 15 * 60

    let gym: GymStore
    let rest = RestTimer()
    /// Whether the user wants a Live Activity during workouts (Settings › Training).
    private(set) var liveActivityEnabled: Bool
    /// A session to open, asked for by tapping the Live Activity. The Training tab opens it and clears it.
    var openRequest: UUID?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let managesActivities: Bool
    @ObservationIgnored private var started = false
    /// The session the running rest belongs to.
    @ObservationIgnored private(set) var restSessionID: UUID?
    @ObservationIgnored private var wasResting = false
    @ObservationIgnored private var seenFinishedCount = 0
    @ObservationIgnored private var goUntil: Date?
    @ObservationIgnored private var goAlert = false
    @ObservationIgnored private var goTask: Task<Void, Never>?
    @ObservationIgnored private var pushed: [String: GymActivityContent.State] = [:]
    /// Sessions whose activity the user swiped away: not started again.
    @ObservationIgnored private var dismissedSessions: Set<UUID> = []
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var syncAgain = false

    /// `managesActivities: false` never touches ActivityKit (tests).
    init(gym: GymStore? = nil, defaults: UserDefaults = .standard, managesActivities: Bool = true) {
        self.gym = gym ?? GymStore()
        self.defaults = defaults
        self.managesActivities = managesActivities
        liveActivityEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    // MARK: Lifecycle

    /// Once per launch: picks up a rest the activity was showing, then keeps the activity in step.
    func start() {
        guard !started else { return }
        started = true
        if managesActivities { resumeRestFromActivity() }
        observe()
        sync()
    }

    func setLiveActivityEnabled(_ enabled: Bool) {
        guard enabled != liveActivityEnabled else { return }
        liveActivityEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
    }

    /// The session a Live Activity is for: the one in progress, started today. Past days never get one.
    var liveSession: GymSession? {
        guard let s = gym.activeSession, Calendar.current.isDateInToday(s.start) else { return nil }
        return s
    }

    /// Whether leaving the logging screen of `sessionID` keeps its rest running (it stays on the island).
    func keepsRestRunning(for sessionID: UUID) -> Bool {
        liveActivityEnabled && liveSession?.id == sessionID
    }

    // MARK: Actions (logging screen and Live Activity buttons)

    /// Marks a set done (or not) and starts the rest that follows it. The logging screen's check.
    @discardableResult
    func toggleSet(session id: UUID, exercise exerciseID: UUID, set setID: UUID, now: Date = .now) -> RestPlan? {
        let plan = gym.toggleSetPlanningRest(session: id, exercise: exerciseID, set: setID, now: now)
        applyRest(plan, session: id, now: now)
        return plan
    }

    /// Completes the session's current set and starts the rest that follows it. "Complete set".
    @discardableResult
    func completeCurrentSet(session id: UUID, now: Date = .now) -> RestPlan? {
        start()
        let plan = gym.completeCurrentSet(session: id, now: now)
        applyRest(plan, session: id, now: now)
        return plan
    }

    /// "+15 s".
    func addToRest(_ seconds: Int, now: Date = .now) {
        start()
        rest.adjust(by: seconds, now: now)
    }

    /// "Skip".
    func skipRest() {
        start()
        rest.cancel()
    }

    private func applyRest(_ plan: RestPlan?, session id: UUID, now: Date) {
        if let plan {
            restSessionID = id
            rest.start(plan, now: now)
        } else if rest.isRunning, rest.remaining(at: now) <= 0 {
            rest.cancel()   // ran out while the app was suspended
        }
    }

    // MARK: Keeping the activity in step

    private func observe() {
        withObservationTracking {
            _ = gym.sessions
            _ = rest.endDate
            _ = rest.finishedCount
            _ = liveActivityEnabled
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.sync()
                self?.observe()
            }
        }
    }

    func sync() {
        Task { await syncNow() }
    }

    /// Brings the activity up to date: starts, updates or ends it. Safe to call often; nothing is sent
    /// when the content did not change. Never throws and never blocks logging.
    func syncNow() async {
        noteRestTransitions(now: .now)
        guard managesActivities else { return }
        if syncing { syncAgain = true; return }
        syncing = true
        repeat {
            syncAgain = false
            await syncOnce(now: .now)
        } while syncAgain
        syncing = false
    }

    /// The rest ending (by itself or skipped) turns on the "Go" emphasis for a few seconds; an end on
    /// time, with rest alerts on, also alerts.
    private func noteRestTransitions(now: Date) {
        let resting = rest.isRunning
        defer {
            wasResting = resting
            seenFinishedCount = rest.finishedCount
        }
        guard wasResting, !resting else { return }
        guard let s = liveSession, s.id == restSessionID else { return }
        goUntil = now.addingTimeInterval(Self.goDuration)
        goAlert = rest.finishedCount > seenFinishedCount && gym.restAlertsEnabled
        goTask?.cancel()
        goTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.goDuration))
            guard !Task.isCancelled else { return }
            self?.goUntil = nil
            await self?.syncNow()
        }
    }

    /// The content for a session right now, from the store and the rest countdown.
    func content(for s: GymSession, now: Date) -> GymActivityContent.State {
        let restNow = rest.endDate.flatMap { end -> GymActivityContent.RestSnapshot? in
            restSessionID == s.id ? .init(plan: rest.plan, end: end, total: rest.total) : nil
        }
        let showingGo = goUntil.map { $0 > now } ?? false
        return GymActivityContent.state(for: s, rest: restNow, showingGo: showingGo, now: now)
    }

    private func syncOnce(now: Date) async {
        let enabled = liveActivityEnabled && ActivityAuthorizationInfo().areActivitiesEnabled
        let target = enabled ? liveSession : nil
        let all = Activity<GymActivityAttributes>.activities

        for activity in all where activity.activityState == .dismissed {
            dismissedSessions.insert(activity.attributes.sessionID)
        }
        // Anything not for the target session ends: with the summary when its session was finished,
        // right away when it was discarded, deleted, moved to another day or the setting is off.
        for activity in all where activity.attributes.sessionID != target?.id && isLive(activity) {
            pushed[activity.id] = nil
            if enabled, let s = gym.session(activity.attributes.sessionID), s.isFinished {
                let state = content(for: s, now: now)
                await activity.end(ActivityContent(state: state, staleDate: nil),
                                   dismissalPolicy: .after(now.addingTimeInterval(Self.summaryDismissal)))
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        guard let s = target else { return }

        let state = content(for: s, now: now)
        let content = ActivityContent(state: state, staleDate: GymActivityContent.staleDate(for: state, goUntil: goUntil))
        let mine = all.filter { $0.attributes.sessionID == s.id && isLive($0) }
        if let activity = mine.first {
            for extra in mine.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
            guard pushed[activity.id] != state else { return }
            pushed[activity.id] = state
            var alert: AlertConfiguration?
            if state.phase == .go, goAlert {
                goAlert = false
                // Already localized by the app; a key the catalogue doesn't have is shown as it is.
                alert = AlertConfiguration(title: LocalizedStringResource(stringLiteral: L("Rest finished")),
                                           body: LocalizedStringResource(stringLiteral: GymActivityContent.alertBody(state)),
                                           sound: .default)
            }
            await activity.update(content, alertConfiguration: alert)
        } else if !dismissedSessions.contains(s.id) {
            do {
                let activity = try Activity.request(attributes: GymActivityAttributes(sessionID: s.id, routineName: s.displayName),
                                                    content: content, pushType: nil)
                pushed[activity.id] = state
            } catch {
                // Not allowed right now (app in the background, too many activities…): try on the next change.
            }
        }
    }

    private func isLive(_ activity: Activity<GymActivityAttributes>) -> Bool {
        activity.activityState == .active || activity.activityState == .stale
    }

    /// After a relaunch the countdown lives on only in the activity: pick it up so "+15 s" and "Skip" work.
    private func resumeRestFromActivity() {
        let now = Date.now
        guard let activity = Activity<GymActivityAttributes>.activities.first(where: isLive),
              let s = gym.session(activity.attributes.sessionID), !s.isFinished,
              activity.content.state.phase == .resting, let r = activity.content.state.rest, r.end > now else { return }
        let total = r.end.timeIntervalSince(r.start)
        let next = r.kind == .betweenExercises ? s.currentSet.map { s.exercises[$0.exercise].exercise } : nil
        let plan = RestPlan(kind: r.kind == .betweenExercises ? .betweenExercises : .betweenSets, seconds: Int(total.rounded()), next: next)
        restSessionID = s.id
        rest.resume(plan, total: total, endDate: r.end, now: now)
    }
}
