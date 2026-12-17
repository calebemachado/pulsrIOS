import ActivityKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(MetricsStore.self) private var store
    @Environment(ReminderCoordinator.self) private var reminders
    @Environment(GymStore.self) private var gym
    @Environment(GymActivityController.self) private var live
    @Environment(\.dismiss) private var dismiss
    @State private var draft = UserProfile()
    @State private var customMaxHR = false
    @State private var showImporter = false
    @State private var confirmRemove = false
    @State private var importMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Profile") {
                    TextField("Name", text: $draft.name)
                    Stepper(L("Age: %@", "\(draft.age)"), value: $draft.age, in: 14...99)
                    Picker("Sex", selection: $draft.sex) {
                        ForEach(Sex.allCases) { Text($0.title.loc).tag($0) }
                    }
                }
                Section {
                    Stepper(L("Sleep goal: %@", TimeInterval(draft.sleepGoalHours * 3600).hoursMinutes), value: $draft.sleepGoalHours, in: 6...10, step: 0.25)
                    Toggle("Custom max heart rate", isOn: $customMaxHR)
                    if customMaxHR {
                        Stepper(L("Max HR: %@ bpm", "\(draft.maxHeartRateOverride ?? 190)"),
                                value: Binding(get: { draft.maxHeartRateOverride ?? 190 }, set: { draft.maxHeartRateOverride = $0 }),
                                in: 140...220)
                    } else {
                        LabeledContent("Estimated max HR", value: "\(Int(draft.maxHeartRate)) bpm")
                    }
                } header: {
                    Text("Scoring")
                } footer: {
                    Text("Max heart rate sets your heart-rate zones. If you know yours from a test or race, enter it for more accurate Strain.")
                }
                Section {
                    Picker("Data source", selection: Binding(get: { store.source }, set: { store.source = $0 })) {
                        Text("Apple Watch (Health)").tag(MetricsStore.Source.health)
                        Text("Demo data").tag(MetricsStore.Source.demo)
                    }
                    Button("Re-request Health access") { Task { await store.connect() } }
                } header: {
                    Text("Data")
                } footer: {
                    Text("To change individual permissions open Settings → Health → Data Access & Devices → Pulsr.")
                }
                Section {
                    Button("Import scale CSV…") { showImporter = true }
                    if !store.scaleRecords.isEmpty {
                        LabeledContent("Imported weigh-ins", value: "\(store.scaleRecords.count)")
                        Button("Remove imported data", role: .destructive) { confirmRemove = true }
                    }
                    if let importMessage { Text(importMessage).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Smart scale")
                } footer: {
                    Text("Apple Health only receives weight, BMI and body fat from the scale. To add muscle mass, body water, bone mass and the rest, export the CSV from the scale's page in the Tuya Smart app and import it here, or share it straight to Pulsr. Imported data stays on this iPhone.")
                }
                Section {
                    Toggle("Journal at 22:00", isOn: Bindable(reminders).journalEvening)
                    Toggle("Yesterday's journal at 11:00", isOn: Bindable(reminders).journalMorning)
                    Toggle("Weigh-in after 3 and 7 days", isOn: Bindable(reminders).weighIn)
                    if reminders.notificationsBlocked && reminders.settings.anyEnabled {
                        Text("Notifications are turned off for Pulsr. Turn them on in Settings → Notifications → Pulsr to receive reminders.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Open Settings") { reminders.openSystemSettings() }
                    }
                } header: {
                    Text("Reminders")
                } footer: {
                    Text("Reminders are scheduled on this iPhone and only appear while there is something left to do. The weigh-in reminders need a weight in Apple Health or an imported CSV.")
                }
                Section {
                    Toggle("Rest timer alerts", isOn: Binding(get: { gym.restAlertsEnabled }, set: { gym.setRestAlerts($0) }))
                    Toggle("Live Activity during workouts", isOn: Binding(get: { live.liveActivityEnabled }, set: { live.setLiveActivityEnabled($0) }))
                    if live.liveActivityEnabled && !ActivityAuthorizationInfo().areActivitiesEnabled {
                        Text("Live Activities are turned off for Pulsr. Turn them on in Settings → Pulsr → Live Activities.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Training")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("When off, the rest timer still counts down but nothing alerts you at the end: no notification, haptic or sound, on iPhone or Apple Watch. This applies right away on both.")
                        Text("The Live Activity shows the current set and the rest countdown on the Lock Screen and in the Dynamic Island while a workout started today is in progress.")
                    }
                }
                Section("About") {
                    Link(destination: URL(string: "https://github.com/calebemachado/pulsrIOS")!) {
                        Label("Source code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                    Text("Pulsr is not a medical device. Scores are estimates for wellness purposes only.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background { AuroraBackground(accent: Theme.green) }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        if !customMaxHR { draft.maxHeartRateOverride = nil }
                        store.profile = draft
                        dismiss()
                    }
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            switch result {
            case .success(let url): importMessage = store.importScaleCSV(from: url)
            case .failure(let error): importMessage = error.localizedDescription
            }
        }
        .confirmationDialog("Remove all imported weigh-ins?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove imported data", role: .destructive) {
                store.removeImportedScaleData()
                importMessage = L("Imported data removed.")
            }
        } message: {
            Text("Readings from Apple Health are not affected.")
        }
        .onAppear {
            draft = store.profile
            customMaxHR = store.profile.maxHeartRateOverride != nil
        }
    }
}
