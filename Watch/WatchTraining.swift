import SwiftUI
import UserNotifications
import WatchKit

/// Alerts at the end of a rest. The Workout app is usually frontmost during a gym session, so the
/// alarm is a local notification scheduled for the end of the rest; when Pulsr itself is on screen
/// it plays a haptic instead (and the notification is not shown twice).
@MainActor
final class RestAlarm: NSObject, UNUserNotificationCenterDelegate {
    static let shared = RestAlarm()
    private static let id = "pulsr.rest"
    private var asked = false
    private weak var timer: RestTimer?
    /// The "rest timer alerts" setting; with it off nothing is scheduled and no permission is asked.
    private(set) var alertsEnabled = true

    func attach(to timer: RestTimer) {
        self.timer = timer
        UNUserNotificationCenter.current().delegate = self
        timer.onSchedule = { [weak self] end in self?.schedule(end) }
    }

    /// The setting changed: turning it off cancels the pending notification, turning it on arms a running rest.
    func setAlerts(enabled: Bool) {
        alertsEnabled = enabled
        schedule(enabled ? timer?.endDate : nil)
    }

    private func schedule(_ end: Date?) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.id])
        center.removeDeliveredNotifications(withIdentifiers: [Self.id])
        guard alertsEnabled, let end else { return }
        let next = timer?.plan?.next
        Task {
            // Asked the first time a timer is used, not at launch.
            if !asked {
                asked = true
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            guard alertsEnabled else { return }   // switched off while the permission prompt was up
            let seconds = end.timeIntervalSinceNow
            guard seconds > 0.5 else { return }
            let content = UNMutableNotificationContent()
            content.title = L("Rest is over")
            content.body = next.map { L("Next exercise: %@.", $0.displayName) } ?? L("Time for your next set.")
            content.sound = .default
            content.interruptionLevel = .active
            let request = UNNotificationRequest(identifier: Self.id, content: content,
                                                trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false))
            try? await center.add(request)
        }
    }

    /// Pulsr is on screen: the in-app haptic already played, so the banner is not needed.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let active = await MainActor.run { WKApplication.shared().applicationState == .active }
        return active ? [] : [.banner, .sound]
    }
}

struct TrainingPage: View {
    @Environment(GymStore.self) private var gym
    @State private var open: UUID?

    var body: some View {
        NavigationStack {
            List {
                if let active = gym.activeSession {
                    Button { open = active.id } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Continue").font(.caption2).foregroundStyle(Theme.training)
                            Text(active.displayName).font(.headline)
                            Text(L("%@ of %@ sets", "\(active.doneSetCount)", "\(active.setCount)")).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink { RestTimerView(initial: 90, presets: [60, 90, 120]) } label: {
                    Label("Rest timer", systemImage: "timer")
                }
                Section("Routines") {
                    if gym.routines.isEmpty {
                        Text("Create routines in the Training tab of Pulsr on your iPhone.").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(gym.routines) { r in
                        Button {
                            open = gym.startSession(routineID: r.id, on: .now).id
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name).font(.headline)
                                Text(L("%@ exercises", "\(r.exercises.count)")).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(r.exercises.isEmpty)
                    }
                }
            }
            .navigationTitle("Training")
            .navigationDestination(item: $open) { WatchSessionView(sessionID: $0) }
        }
    }
}

/// One set at a time: the current exercise, its target, Done, then the rest.
struct WatchSessionView: View {
    @Environment(GymStore.self) private var gym
    @Environment(\.dismiss) private var dismiss
    var sessionID: UUID
    @State private var index: Int?
    @State private var resting: RestPlan?

    var body: some View {
        if let s = gym.session(sessionID), !s.exercises.isEmpty {
            let i = (index ?? s.exercises.firstIndex { !$0.isComplete } ?? s.exercises.count - 1).clamped(0, s.exercises.count - 1)
            let e = s.exercises[i]
            let next = e.sets.firstIndex { !$0.done }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button { index = max(i - 1, 0) } label: { Image(systemName: "chevron.left") }
                            .disabled(i == 0)
                        Spacer()
                        Text(L("%@ of %@", "\(i + 1)", "\(s.exercises.count)")).font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Button { index = min(i + 1, s.exercises.count - 1) } label: { Image(systemName: "chevron.right") }
                            .disabled(i == s.exercises.count - 1)
                    }
                    .buttonStyle(.plain)
                    Text(e.exercise.displayName).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    if let k = next {
                        let set = e.sets[k]
                        Text(L("Set %@ of %@", "\(k + 1)", "\(e.sets.count)")).font(.caption).foregroundStyle(Theme.training)
                        HStack(spacing: 6) {
                            Button { change(s, e, set) { $0.reps = max(1, $0.reps - 1) } } label: { Image(systemName: "minus") }
                                .frame(width: 34)
                            VStack(spacing: 0) {
                                Text("\(set.reps)").font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                                Text(GymFormat.loadWithUnit(set.loadKg)).font(.caption2).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            Button { change(s, e, set) { $0.reps += 1 } } label: { Image(systemName: "plus") }
                                .frame(width: 34)
                        }
                        .accessibilityElement(children: .contain)
                        Button {
                            let plan = gym.toggleSetPlanningRest(session: s.id, exercise: e.id, set: set.id)
                            if e.sets.filter({ !$0.done }).count == 1, let after = s.exercises.indices.first(where: { $0 > i && !s.exercises[$0].isComplete }) {
                                index = after
                            }
                            resting = plan
                        } label: {
                            Label("Set done", systemImage: "checkmark").frame(maxWidth: .infinity)
                        }
                        .tint(Theme.green)
                        .buttonStyle(.borderedProminent)
                    } else {
                        Label("All sets done", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.green)
                    }
                    Button { resting = RestPlan(kind: .betweenSets, seconds: e.restSeconds, next: nil) } label: {
                        Label(L("Rest %@", GymFormat.rest(e.restSeconds)), systemImage: "timer").frame(maxWidth: .infinity)
                    }
                    Button {
                        gym.finish(s.id)
                        dismiss()
                    } label: {
                        Text(s.exercises.allSatisfy(\.isComplete) ? L("Finish workout") : L("Finish early")).frame(maxWidth: .infinity)
                    }
                    .tint(Theme.training)
                }
            }
            .navigationTitle(s.displayName)
            .sheet(item: Binding(get: { resting.map(RestRequest.init) }, set: { resting = $0?.plan })) { r in
                RestTimerView(initial: r.plan.seconds, presets: [], plan: r.plan)
            }
        } else {
            Text("This workout has no exercises.").font(.footnote)
        }
    }

    private func change(_ s: GymSession, _ e: SessionExercise, _ set: PerformedSet, _ edit: (inout PerformedSet) -> Void) {
        gym.updateSet(session: s.id, exercise: e.id, set: set.id, edit)
    }
}

private struct RestRequest: Identifiable {
    var plan: RestPlan
    var id: String { "\(plan.kind)-\(plan.seconds)-\(plan.next?.id ?? "")" }
}

/// The rest countdown: adjustable by 15 s, started by hand. With presets it doubles as a standalone timer.
struct RestTimerView: View {
    @Environment(RestTimer.self) private var rest
    @Environment(GymStore.self) private var gym
    @State var initial: Int
    var presets: [Int]
    /// Which rest this is, when it follows a set; nil for the standalone timer.
    var plan: RestPlan?

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let plan = rest.isRunning ? rest.plan : plan {
                    VStack(spacing: 0) {
                        Text(plan.kind == .betweenExercises ? "Rest between exercises" : "Rest between sets")
                            .font(.caption2).foregroundStyle(Theme.training)
                        if let next = plan.next {
                            Text(L("Next: %@", next.displayName)).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .multilineTextAlignment(.center)
                }
                if rest.isRunning {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = rest.remaining(at: context.date)
                        ScoreRing(progress: rest.total > 0 ? left / rest.total : 0, colors: [Theme.training.opacity(0.7), Theme.training], lineWidth: 7) {
                            Text(GymFormat.rest(Int(left.rounded(.up))))
                                .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                        }
                        .frame(width: 110, height: 110)
                    }
                    HStack {
                        Button("−15") { rest.adjust(by: -15) }
                        Button("+15") { rest.adjust(by: 15) }
                    }
                    Button("Cancel", role: .destructive) { rest.cancel() }
                } else {
                    Text(GymFormat.rest(initial)).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit()
                    HStack {
                        Button("−15") { initial = max(initial - 15, 15) }
                        Button("+15") { initial = min(initial + 15, 600) }
                    }
                    if !presets.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(presets, id: \.self) { p in
                                Button(GymFormat.rest(p)) { initial = p }
                                    .font(.caption2)
                                    .tint(p == initial ? Theme.training : nil)
                            }
                        }
                    }
                    Button {
                        if var plan { plan.seconds = initial; rest.start(plan) } else { rest.start(seconds: initial) }
                    } label: {
                        Label("Start rest", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .tint(Theme.training)
                    .buttonStyle(.borderedProminent)
                }
                Toggle("Rest timer alerts", isOn: Binding(get: { gym.restAlertsEnabled }, set: { gym.setRestAlerts($0) }))
                    .font(.footnote)
                    .tint(Theme.training)
            }
        }
        .navigationTitle("Rest")
    }
}
