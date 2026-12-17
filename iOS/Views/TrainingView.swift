import SwiftUI

/// The Training tab: gym routines, starting a session for any day, and the history of sessions.
struct TrainingView: View {
    @Environment(GymStore.self) private var gym
    @Environment(GymActivityController.self) private var live
    @State private var logDate = Date.now
    @State private var logRoutine: UUID?
    @State private var openSession: UUID?
    @State private var openRoutine: UUID?
    @State private var renaming: WorkoutRoutine?
    @State private var renameText = ""
    @State private var deleting: WorkoutRoutine?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                if let active = gym.activeSession { inProgress(active) }
                logCard
                routinesSection
                historySection
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background { AuroraBackground(accent: Theme.training, secondary: Theme.strain[1]) }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $openSession) { GymSessionLogView(sessionID: $0) }
        .navigationDestination(item: $openRoutine) { RoutineEditorView(routineID: $0) }
        .alert("Rename routine", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                let name = renameText.trimmingCharacters(in: .whitespaces)
                if let r = renaming, !name.isEmpty { gym.updateRoutine(r.id) { $0.name = name } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(L("Delete “%@”?", deleting?.name ?? ""), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete routine", role: .destructive) { if let r = deleting { gym.deleteRoutine(r.id) }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text(L("“%@” and its %@ exercises will be deleted from your iPhone and Apple Watch. Sessions you already logged with it stay in your history. This can't be undone.", deleting?.name ?? "", "\(deleting?.exercises.count ?? 0)"))
        }
        .onChange(of: live.openRequest, initial: true) {
            guard let id = live.openRequest else { return }
            live.openRequest = nil
            if gym.session(id) != nil { openSession = id }
        }
        .onAppear { if logRoutine == nil || logRoutine.flatMap(gym.routine) == nil { logRoutine = gym.routines.first?.id } }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Training").font(.largeTitle.weight(.bold))
                Text("Your gym routines and what you lifted").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.top, 8)
    }

    private func inProgress(_ s: GymSession) -> some View {
        Button { openSession = s.id } label: {
            GlassCard(tint: Theme.training) {
                HStack(spacing: 14) {
                    Image(systemName: "figure.strengthtraining.traditional").font(.title2).foregroundStyle(Theme.training)
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow(text: "In progress")
                        Text(s.displayName).font(.headline)
                        Text(L("%@ of %@ sets · started %@", "\(s.doneSetCount)", "\(s.setCount)", s.start.shortTime))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var logCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: "Log a workout")
                DatePicker("Day", selection: $logDate, in: ...Date.now, displayedComponents: .date)
                Picker("Routine", selection: $logRoutine) {
                    ForEach(gym.routines) { r in Text(r.name).tag(Optional(r.id)) }
                    Text("No routine").tag(UUID?.none)
                }
                .pickerStyle(.menu)
                Button {
                    openSession = gym.startSession(routineID: logRoutine, on: logDate).id
                } label: {
                    Label(Calendar.current.isDateInToday(logDate) ? L("Start workout") : L("Log workout"), systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.training)
            }
        }
    }

    private var routinesSection: some View {
        VStack(spacing: 10) {
            HStack {
                SectionTitle(title: "Routines")
                Button {
                    openRoutine = gym.newRoutine(named: L("New routine")).id
                } label: {
                    Label("New routine", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
                .padding(.top, 10)
            }
            if gym.routines.isEmpty {
                GlassCard {
                    Text("Create a routine for each gym day, such as Chest or Legs, with the exercises in the order you do them.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(gym.routines) { r in routineRow(r) }
        }
    }

    private func routineRow(_ r: WorkoutRoutine) -> some View {
        HStack(spacing: 12) {
            Button { openRoutine = r.id } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.name).font(.headline)
                    Text(routineDetail(r)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Menu {
                Button("Edit", systemImage: "pencil") { openRoutine = r.id }
                Button("Rename", systemImage: "character.cursor.ibeam") { renameText = r.name; renaming = r }
                Button("Duplicate", systemImage: "plus.square.on.square") { gym.duplicateRoutine(r.id) }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = r }
            } label: {
                Image(systemName: "ellipsis").frame(width: 36, height: 36)
            }
            .accessibilityLabel("More")
            Button {
                openSession = gym.startSession(routineID: r.id, on: .now).id
            } label: {
                Image(systemName: "play.fill").frame(width: 36, height: 36)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.training)
            .accessibilityLabel(L("Start %@", r.name))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .contextMenu {
            Button("Rename", systemImage: "character.cursor.ibeam") { renameText = r.name; renaming = r }
            Button("Duplicate", systemImage: "plus.square.on.square") { gym.duplicateRoutine(r.id) }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = r }
        }
    }

    private func routineDetail(_ r: WorkoutRoutine) -> String {
        guard !r.exercises.isEmpty else { return L("No exercises yet") }
        let muscles = r.muscles.map(\.title.loc).joined(separator: ", ")
        return L("%@ exercises · %@", "\(r.exercises.count)", muscles)
    }

    @ViewBuilder private var historySection: some View {
        let finished = gym.sessions.filter(\.isFinished)
        let byDay = Dictionary(grouping: finished, by: \.date)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "History")
            if finished.isEmpty {
                GlassCard {
                    Text("Sessions you finish appear here, next to the workout your Apple Watch recorded that day.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                Eyebrow(text: day.dayLabel).padding(.horizontal, 6).padding(.top, 4)
                ForEach(byDay[day]!.sorted { $0.start > $1.start }) { s in
                    NavigationLink(value: Route.gymSession(s.id)) { SessionRow(session: s) }
                        .buttonStyle(.plain)
                }
            }
        }
    }
}

struct SessionRow: View {
    var session: GymSession

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.displayName).font(.headline)
                Text(L("%@ sets · %@", "\(session.doneSetCount)", GymFormat.volume(session.volume)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let w = session.workout {
                HStack(spacing: 5) {
                    Image(systemName: "applewatch")
                    if let strain = w.strain { Text(strain.oneDecimal).monospacedDigit() }
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.strain[0].opacity(0.3), in: .capsule)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}
