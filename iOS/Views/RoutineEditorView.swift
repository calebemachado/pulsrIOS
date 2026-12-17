import SwiftUI

/// Edits a routine: its name and the ordered list of exercises with their targets.
struct RoutineEditorView: View {
    @Environment(GymStore.self) private var gym
    var routineID: UUID
    @State private var picking = false
    @State private var editing: PlannedExercise?
    @State private var removing: [PlannedExercise] = []

    var body: some View {
        if let routine = gym.routine(routineID) {
            List {
                Section {
                    TextField("Routine name", text: Binding(get: { routine.name }, set: { name in gym.updateRoutine(routineID) { $0.name = name } }))
                        .font(.title3.weight(.semibold))
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section {
                    ForEach(routine.exercises) { p in
                        Button { editing = p } label: { PlannedRow(planned: p) }
                            .buttonStyle(.plain)
                    }
                    .onMove { from, to in gym.updateRoutine(routineID) { $0.exercises.move(fromOffsets: from, toOffset: to) } }
                    // Swiping (or the red minus in Edit mode) only asks; the exercise goes after the confirmation.
                    .onDelete { offsets in removing = offsets.map { routine.exercises[$0] } }
                    Button { picking = true } label: {
                        Label("Add exercise", systemImage: "plus.circle.fill").foregroundStyle(Theme.training)
                    }
                } header: {
                    Text("Exercises")
                } footer: {
                    if routine.exercises.count > 1 {
                        Text("Touch and hold an exercise to drag it into place, or tap Edit. Swipe left to remove.")
                    }
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section {
                    Stepper(value: Binding(get: { routine.restBetweenExercises },
                                           set: { v in gym.updateRoutine(routineID) { $0.restBetweenExercises = v } }),
                            in: 0...600, step: 15) {
                        LabeledContent("Rest between exercises", value: routine.restBetweenExercises == 0 ? L("Off") : GymFormat.rest(routine.restBetweenExercises))
                    }
                } footer: {
                    Text("Starts after the last set of an exercise, before the next one. The rest between sets is set for each exercise. 0 turns it off.")
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))
            }
            .scrollContentBackground(.hidden)
            .background { AuroraBackground(accent: Theme.training) }
            .navigationTitle("Routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if !routine.exercises.isEmpty { EditButton() } }
            .sheet(isPresented: $picking) {
                ExercisePickerView { exercise in
                    gym.updateRoutine(routineID) { $0.exercises.append(PlannedExercise(exercise: exercise)) }
                }
            }
            .confirmationDialog(removeTitle, isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } }),
                                titleVisibility: .visible) {
                Button(removing.count > 1 ? L("Remove exercises") : L("Remove exercise"), role: .destructive) {
                    let ids = Set(removing.map(\.id))
                    gym.updateRoutine(routineID) { $0.exercises.removeAll { ids.contains($0.id) } }
                    removing = []
                }
                Button("Cancel", role: .cancel) { removing = [] }
            } message: {
                Text("This can't be undone.")
            }
            .sheet(item: $editing) { p in
                PlannedExerciseEditor(planned: p) { updated in
                    gym.updateRoutine(routineID) { r in
                        if let i = r.exercises.firstIndex(where: { $0.id == updated.id }) { r.exercises[i] = updated }
                    }
                }
            }
        } else {
            ContentUnavailableView("Routine deleted", systemImage: "trash")
        }
    }
}

extension RoutineEditorView {
    fileprivate var removeTitle: String {
        removing.count == 1 ? L("Remove “%@” from this routine?", removing[0].exercise.displayName)
                            : L("Remove %@ exercises from this routine?", "\(removing.count)")
    }
}

struct PlannedRow: View {
    var planned: PlannedExercise

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: planned.exercise.muscle.symbol).frame(width: 26).foregroundStyle(Theme.training)
            VStack(alignment: .leading, spacing: 2) {
                Text(planned.exercise.displayName).font(.callout.weight(.semibold))
                Text(GymFormat.plan(planned)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Image(systemName: "slider.horizontal.3").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }
}

/// Targets for one exercise of a routine.
struct PlannedExerciseEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var planned: PlannedExercise
    var onSave: (PlannedExercise) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $planned.sets, in: 1...12) {
                        LabeledContent("Sets", value: "\(planned.sets)")
                    }
                    Stepper(value: $planned.reps, in: 1...100) {
                        LabeledContent("Reps", value: "\(planned.reps)")
                    }
                    LoadField(title: "Load", kg: $planned.loadKg)
                    Stepper(value: $planned.restSeconds, in: 0...600, step: 15) {
                        LabeledContent("Rest", value: GymFormat.rest(planned.restSeconds))
                    }
                } header: {
                    Text(planned.exercise.muscle.title.loc)
                } footer: {
                    Text("Leave the load empty for bodyweight exercises. When you log this routine, the sets start from what you did last time.")
                }
            }
            .navigationTitle(planned.exercise.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(planned); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A load typed in the user's unit and stored in kilograms; empty means bodyweight.
struct LoadField: View {
    var title: String
    @Binding var kg: Double?

    var body: some View {
        LabeledContent(title.loc) {
            HStack(spacing: 4) {
                TextField("Bodyweight", value: Binding(get: { kg.map(BodyUnits.display(kg:)) },
                                                       set: { kg = $0.flatMap { $0 > 0 ? GymFormat.kg(fromDisplay: $0) : nil } }),
                          format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                Text(BodyUnits.weightUnit).foregroundStyle(.secondary)
            }
        }
    }
}

/// The exercise catalogue, by muscle group, with search and custom exercises.
struct ExercisePickerView: View {
    @Environment(GymStore.self) private var gym
    @Environment(\.dismiss) private var dismiss
    var onPick: (Exercise) -> Void

    @State private var search = ""
    @State private var muscle: MuscleGroup?
    @State private var added: [String: Int] = [:]
    @State private var customForm: CustomExerciseSeed?
    @State private var deletingCustom: Exercise?

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var filtered: [Exercise] {
        gym.allExercises.filter { e in
            (muscle == nil || e.muscle == muscle) &&
            (query.isEmpty || e.displayName.localizedStandardContains(query) || e.name.localizedStandardContains(query))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // The way to add your own exercise sits at the top, not after the whole catalogue.
                    Button {
                        customForm = CustomExerciseSeed(name: "", muscle: muscle)
                    } label: {
                        Label("Add custom exercise", systemImage: "plus.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.training)
                    if !query.isEmpty, gym.existingExercise(named: query) == nil {
                        Button {
                            customForm = CustomExerciseSeed(name: query, muscle: muscle)
                        } label: {
                            Label(L("Add “%@” as a new exercise", query), systemImage: "plus")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .tint(Theme.training)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

                Section {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            chip(nil)
                            ForEach(MuscleGroup.allCases) { chip($0) }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.hidden)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                .listRowBackground(Color.clear)

                let groups = Dictionary(grouping: filtered, by: \.muscle)
                ForEach(MuscleGroup.allCases.filter { groups[$0] != nil }) { group in
                    Section(group.title.loc) {
                        ForEach(groups[group]!.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }) { e in
                            Button { pick(e) } label: {
                                HStack {
                                    Text(e.displayName).foregroundStyle(.primary)
                                    Spacer()
                                    if let n = added[e.id] {
                                        Label(n > 1 ? "×\(n)" : "", systemImage: "checkmark.circle.fill")
                                            .labelStyle(TrailingIconLabelStyle())
                                            .foregroundStyle(Theme.green)
                                    } else {
                                        Image(systemName: "plus.circle").foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .contextMenu {
                                if e.isCustom {
                                    Button("Delete custom exercise", systemImage: "trash", role: .destructive) { deletingCustom = e }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: Text("Search exercises"))
            .navigationTitle("Add exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sensoryFeedback(.selection, trigger: added)
            .sheet(item: $customForm) { seed in
                CustomExerciseForm(seed: seed) { name, group in
                    pick(gym.addCustomExercise(name, muscle: group))
                    search = ""
                }
            }
            .confirmationDialog(L("Delete “%@”?", deletingCustom?.name ?? ""),
                                isPresented: Binding(get: { deletingCustom != nil }, set: { if !$0 { deletingCustom = nil } }),
                                titleVisibility: .visible) {
                Button("Delete exercise", role: .destructive) {
                    if let e = deletingCustom { gym.deleteCustomExercise(e.id) }
                    deletingCustom = nil
                }
                Button("Cancel", role: .cancel) { deletingCustom = nil }
            } message: {
                Text("Routines and workouts that already use it keep it. This can't be undone.")
            }
        }
    }

    private func pick(_ e: Exercise) {
        onPick(e)
        added[e.id, default: 0] += 1
    }

    private func chip(_ group: MuscleGroup?) -> some View {
        let selected = muscle == group
        return Button {
            withAnimation(.snappy) { muscle = group }
        } label: {
            Text(group?.title.loc ?? L("All"))
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
                .background(selected ? Theme.training : Color.primary.opacity(0.08), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

/// What the custom-exercise form opens with: the typed search, and the muscle group chosen in the filter.
struct CustomExerciseSeed: Identifiable {
    let id = UUID()
    var name: String
    var muscle: MuscleGroup?
}

/// A small focused form for an exercise of your own. Its only confirm button adds the exercise, return
/// adds it too, and leaving with a typed name asks first, so a typed name is never dropped silently.
struct CustomExerciseForm: View {
    @Environment(\.dismiss) private var dismiss
    var seed: CustomExerciseSeed
    var onAdd: (String, MuscleGroup) -> Void

    @State private var name: String
    @State private var muscle: MuscleGroup
    @State private var confirmDiscard = false
    @FocusState private var focused: Bool

    init(seed: CustomExerciseSeed, onAdd: @escaping (String, MuscleGroup) -> Void) {
        self.seed = seed
        self.onAdd = onAdd
        _name = State(initialValue: seed.name)
        _muscle = State(initialValue: seed.muscle ?? .chest)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Exercise name", text: $name)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(add)
                        .textInputAutocapitalization(.words)
                    Picker("Muscle group", selection: $muscle) {
                        ForEach(MuscleGroup.allCases) { Text($0.title.loc).tag($0) }
                    }
                } footer: {
                    Text("Add it once and it stays available for your other routines.")
                }
                Section {
                    Button(action: add) {
                        Label("Add exercise", systemImage: "plus.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.training)
                    .disabled(trimmed.isEmpty)
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle("Custom exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if trimmed.isEmpty { dismiss() } else { confirmDiscard = true } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add).disabled(trimmed.isEmpty)
                }
            }
            .confirmationDialog(L("Discard “%@”?", trimmed), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard exercise", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) { focused = true }
            } message: {
                Text("This exercise has not been added yet.")
            }
        }
        .interactiveDismissDisabled(!trimmed.isEmpty)
        .presentationDetents([.medium])
        .onAppear { focused = true }
    }

    private func add() {
        guard !trimmed.isEmpty else { return }
        onAdd(trimmed, muscle)
        dismiss()
    }
}
