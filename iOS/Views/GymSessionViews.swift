import SwiftUI

// MARK: - Logging

/// Logs a gym session set by set, with a rest countdown after each set.
struct GymSessionLogView: View {
    @Environment(GymStore.self) private var gym
    @Environment(MetricsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var sessionID: UUID

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(GymActivityController.self) private var live
    @State private var picking = false
    @State private var confirmDiscard = false
    /// Completed exercises the user opened by hand (they show collapsed otherwise).
    @State private var expanded: Set<UUID> = []
    /// Completed exercises kept open while a field of theirs is being edited; they collapse afterwards.
    @State private var holdOpen: Set<UUID> = []
    @FocusState private var focus: SetFieldID?

    var body: some View {
        if let s = gym.session(sessionID) {
            content(s)
        } else {
            ContentUnavailableView("Session deleted", systemImage: "trash")
        }
    }

    private var animation: Animation? { reduceMotion ? nil : .snappy }
    /// The rest is the app's, shared with the Live Activity's "+15 s" and "Skip".
    private var rest: RestTimer { live.rest }

    private func isCollapsed(_ e: SessionExercise) -> Bool {
        e.isComplete && !expanded.contains(e.id) && !holdOpen.contains(e.id)
    }

    private func setCollapsed(_ collapsed: Bool, _ id: UUID) {
        withAnimation(animation) {
            holdOpen.remove(id)
            if collapsed { expanded.remove(id) } else { expanded.insert(id) }
        }
    }

    /// Collapses a finished exercise and brings the next unfinished one into view.
    private func collapseAndAdvance(_ id: UUID, proxy: ScrollViewProxy) {
        setCollapsed(true, id)
        guard let s = gym.session(sessionID), let i = s.exercises.firstIndex(where: { $0.id == id }),
              let next = s.nextUnfinishedExercise(after: i) else { return }
        let target = s.exercises[next].id
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 50 : 280))
            withAnimation(animation) { proxy.scrollTo(target, anchor: .top) }
        }
    }

    private func toggle(_ set: PerformedSet, in e: SessionExercise, of s: GymSession, proxy: ScrollViewProxy) {
        let wasDone = set.done
        live.toggleSet(session: s.id, exercise: e.id, set: set.id)
        guard !wasDone else {   // un-checking a set reopens its exercise
            withAnimation(animation) { expanded.remove(e.id); holdOpen.remove(e.id) }
            return
        }
        guard gym.session(s.id)?.exercises.first(where: { $0.id == e.id })?.isComplete == true else { return }
        if focus?.exercise == e.id { holdOpen.insert(e.id) } else { collapseAndAdvance(e.id, proxy: proxy) }
    }

    private func content(_ s: GymSession) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(spacing: 16) {
                header(s)
                ForEach(s.exercises) { e in
                    ExerciseLogCard(exercise: e,
                                    isCollapsed: isCollapsed(e),
                                    focus: $focus,
                                    onToggleCollapse: { setCollapsed(!isCollapsed(e), e.id) },
                                    onToggle: { set in toggle(set, in: e, of: s, proxy: proxy) },
                                    onChange: { set in gym.updateSet(session: s.id, exercise: e.id, set: set.id) { $0 = set } },
                                    onAddSet: {
                                        gym.updateSession(s.id) { s in
                                            guard let i = s.exercises.firstIndex(where: { $0.id == e.id }) else { return }
                                            let last = s.exercises[i].sets.last
                                            s.exercises[i].sets.append(PerformedSet(reps: last?.reps ?? 10, loadKg: last?.loadKg))
                                        }
                                    },
                                    onRemoveSet: { set in
                                        gym.updateSession(s.id) { s in
                                            guard let i = s.exercises.firstIndex(where: { $0.id == e.id }) else { return }
                                            s.exercises[i].sets.removeAll { $0.id == set.id }
                                        }
                                    },
                                    onRest: { seconds in
                                        gym.updateSession(s.id) { s in
                                            if let i = s.exercises.firstIndex(where: { $0.id == e.id }) { s.exercises[i].restSeconds = seconds }
                                        }
                                    },
                                    onRemove: { gym.updateSession(s.id) { $0.exercises.removeAll { $0.id == e.id } } })
                    .id(e.id)
                }
                Button { picking = true } label: {
                    Label("Add exercise", systemImage: "plus").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.glass)

                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: "Note")
                        TextField("How did it feel?", text: Binding(get: { s.note ?? "" },
                                                                   set: { text in gym.updateSession(s.id) { $0.note = text.isEmpty ? nil : text } }),
                                  axis: .vertical)
                            .lineLimit(2...5)
                    }
                }

                if s.isFinished {
                    Button { dismiss() } label: {
                        Text("Done").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.training)
                } else {
                    Button {
                        rest.cancel()
                        gym.finish(s.id)
                        gym.relink(days: store.days, isDemo: store.source == .demo)
                        dismiss()
                    } label: {
                        Label("Finish workout", systemImage: "checkmark").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.training)
                    Button("Discard workout", role: .destructive) { confirmDiscard = true }
                        .font(.subheadline)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: focus) { _, new in
            // The field being edited was in an exercise that is done: now it can collapse.
            for id in holdOpen where new?.exercise != id { collapseAndAdvance(id, proxy: proxy) }
        }
        .onAppear {
            // Reopened with finished exercises collapsed: start at the first one still to do.
            guard let first = s.exercises.first(where: { !$0.isComplete }), s.exercises.contains(where: \.isComplete) else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(150))
                proxy.scrollTo(first.id, anchor: .top)
            }
        }
        }
        .background { AuroraBackground(accent: Theme.training) }
        .navigationTitle(s.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if rest.isRunning { RestBar(rest: rest).padding(.horizontal, 16).padding(.bottom, 8) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            }
        }
        .sensoryFeedback(trigger: rest.finishedCount) { _, _ in gym.restAlertsEnabled ? .success : nil }
        .sheet(isPresented: $picking) {
            ExercisePickerView { exercise in
                gym.updateSession(s.id) { s in
                    s.exercises.append(SessionExercise(exercise: exercise, sets: (0..<3).map { _ in PerformedSet(reps: 10, loadKg: nil) }, restSeconds: 90))
                }
            }
        }
        .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard workout", role: .destructive) {
                rest.cancel()
                gym.deleteSession(s.id)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(L("“%@” and the %@ sets you logged will be deleted. This can't be undone.", s.displayName, "\(s.doneSetCount)"))
        }
        // Today's session keeps its rest when you leave the screen: the Live Activity still shows it.
        .onDisappear { if !live.keepsRestRunning(for: sessionID) { rest.cancel() } }
    }

    private func header(_ s: GymSession) -> some View {
        GlassCard(tint: Theme.training) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Eyebrow(text: s.date.dayLabel)
                    Spacer()
                    Text(L("%@ of %@ sets", "\(s.doneSetCount)", "\(s.setCount)"))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                }
                ProgressView(value: Double(s.doneSetCount), total: Double(max(s.setCount, 1)))
                    .tint(Theme.training)
                DatePicker("Started", selection: Binding(get: { s.start }, set: { t in gym.updateSession(s.id) { $0.start = sameDay(t, as: $0.date) } }),
                           displayedComponents: .hourAndMinute)
                if let end = s.end {
                    DatePicker("Ended", selection: Binding(get: { end }, set: { t in gym.updateSession(s.id) { $0.end = max(sameDay(t, as: $0.date), $0.start) } }),
                               displayedComponents: .hourAndMinute)
                }
            }
        }
        .padding(.top, 8)
    }

    /// Keeps a time picked on the clock on the session's own day.
    private func sameDay(_ time: Date, as day: Date) -> Date {
        let cal = Calendar.current, t = cal.dateComponents([.hour, .minute], from: time)
        return cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: day) ?? time
    }
}

/// Identifies a reps or load field, so the log screen knows which exercise the user is typing in.
struct SetFieldID: Hashable {
    var exercise: UUID
    var set: UUID
    var isLoad: Bool
}

struct ExerciseLogCard: View {
    var exercise: SessionExercise
    var isCollapsed: Bool
    var focus: FocusState<SetFieldID?>.Binding
    var onToggleCollapse: () -> Void
    var onToggle: (PerformedSet) -> Void
    var onChange: (PerformedSet) -> Void
    var onAddSet: () -> Void
    var onRemoveSet: (PerformedSet) -> Void
    var onRest: (Int) -> Void
    var onRemove: () -> Void

    @State private var removingSet: PerformedSet?
    @State private var confirmRemoveExercise = false

    var body: some View {
        Group {
            if isCollapsed { collapsedRow } else { fullCard }
        }
        .confirmationDialog(removeSetTitle, isPresented: Binding(get: { removingSet != nil }, set: { if !$0 { removingSet = nil } }),
                            titleVisibility: .visible) {
            Button("Remove set", role: .destructive) { if let set = removingSet { onRemoveSet(set) }; removingSet = nil }
            Button("Cancel", role: .cancel) { removingSet = nil }
        } message: {
            Text(L("It is removed from %@. This can't be undone.", exercise.exercise.displayName))
        }
        .confirmationDialog(L("Remove “%@”?", exercise.exercise.displayName), isPresented: $confirmRemoveExercise, titleVisibility: .visible) {
            Button("Remove exercise", role: .destructive, action: onRemove)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(L("The exercise and its %@ sets are removed from this workout. This can't be undone.", "\(exercise.sets.count)"))
        }
    }

    private var removeSetTitle: String {
        guard let set = removingSet, let i = exercise.sets.firstIndex(where: { $0.id == set.id }) else { return L("Remove this set?") }
        return L("Remove set %@?", "\(i + 1)")
    }

    /// A finished exercise as one tappable row: name, summary, a check and a chevron.
    private var collapsedRow: some View {
        Button(action: onToggleCollapse) {
            GlassCard {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.exercise.displayName).font(.headline)
                        Text(GymFormat.summary(exercise)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.green)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("%@, %@, completed", exercise.exercise.displayName, GymFormat.summary(exercise)))
        .accessibilityValue(L("collapsed"))
        .accessibilityHint(L("Double tap to expand"))
        .accessibilityAddTraits(.isButton)
        .transition(.opacity)
    }

    private var fullCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    if exercise.isComplete {
                        Button(action: onToggleCollapse) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Eyebrow(text: exercise.exercise.muscle.title)
                                    Text(exercise.exercise.displayName).font(.headline).multilineTextAlignment(.leading)
                                }
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(90))
                            }
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(L("%@, %@, completed", exercise.exercise.displayName, GymFormat.summary(exercise)))
                        .accessibilityValue(L("expanded"))
                        .accessibilityHint(L("Double tap to collapse"))
                        .accessibilityAddTraits(.isButton)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Eyebrow(text: exercise.exercise.muscle.title)
                            Text(exercise.exercise.displayName).font(.headline)
                        }
                    }
                    Spacer()
                    Menu {
                        Picker("Rest", selection: Binding(get: { exercise.restSeconds }, set: onRest)) {
                            ForEach(Array(stride(from: 0, through: 300, by: 15)), id: \.self) { Text(GymFormat.rest($0)).tag($0) }
                        }
                        Button("Remove exercise", systemImage: "trash", role: .destructive) { confirmRemoveExercise = true }
                    } label: {
                        Label(GymFormat.rest(exercise.restSeconds), systemImage: "timer")
                            .font(.caption.weight(.semibold)).monospacedDigit()
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.primary.opacity(0.08), in: .capsule)
                    }
                    .accessibilityLabel(L("Rest %@", GymFormat.rest(exercise.restSeconds)))
                }
                HStack {
                    Text("SET").frame(width: 34, alignment: .leading)
                    Text("REPS").frame(maxWidth: .infinity)
                    Text(BodyUnits.weightUnit.uppercased()).frame(maxWidth: .infinity)
                    Color.clear.frame(width: 40, height: 1)
                }
                .font(.system(size: 10.5, weight: .medium, design: .monospaced)).tracking(1.2).foregroundStyle(.secondary)

                ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { i, set in
                    SetRow(index: i + 1, exerciseID: exercise.id, set: set, focus: focus, onToggle: { onToggle(set) }, onChange: onChange)
                        .contextMenu {
                            Button("Remove set", systemImage: "minus.circle", role: .destructive) { removingSet = set }
                        }
                }
                HStack {
                    Button("Add set", systemImage: "plus", action: onAddSet)
                    Spacer()
                    if let last = exercise.sets.last {
                        Button("Remove set", systemImage: "minus", role: .destructive) { removingSet = last }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
                .tint(Theme.training)
            }
        }
        .transition(.opacity)
    }
}

struct SetRow: View {
    var index: Int
    var exerciseID: UUID
    var set: PerformedSet
    var focus: FocusState<SetFieldID?>.Binding
    var onToggle: () -> Void
    var onChange: (PerformedSet) -> Void

    var body: some View {
        HStack {
            Text("\(index)").font(.callout.weight(.bold)).monospacedDigit().frame(width: 34, alignment: .leading)
            TextField("Reps", value: Binding(get: { set.reps }, set: { var s = set; s.reps = max(0, $0); onChange(s) }), format: .number)
                .keyboardType(.numberPad)
                .focused(focus, equals: SetFieldID(exercise: exerciseID, set: set.id, isLoad: false))
                .multilineTextAlignment(.center)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 10))
            TextField("–", value: Binding(get: { set.loadKg.map(BodyUnits.display(kg:)) },
                                          set: { var s = set; s.loadKg = $0.flatMap { $0 > 0 ? GymFormat.kg(fromDisplay: $0) : nil }; onChange(s) }),
                      format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .focused(focus, equals: SetFieldID(exercise: exerciseID, set: set.id, isLoad: true))
                .multilineTextAlignment(.center)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 10))
            Button(action: onToggle) {
                Image(systemName: set.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(set.done ? Theme.green : Color.secondary)
                    .frame(width: 40, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(set.done ? L("Set %@ done", "\(index)") : L("Mark set %@ done", "\(index)"))
            .sensoryFeedback(.impact(weight: .light), trigger: set.done)
        }
        .monospacedDigit()
        .opacity(set.done ? 0.75 : 1)
    }
}

/// The rest countdown pinned above the bottom edge while a rest is running.
struct RestBar: View {
    var rest: RestTimer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = rest.remaining(at: context.date)
            HStack(spacing: 12) {
                Image(systemName: "timer").font(.title3).foregroundStyle(Theme.training)
                VStack(alignment: .leading, spacing: 0) {
                    Eyebrow(text: rest.plan?.kind == .betweenExercises ? "Rest between exercises" : (rest.plan == nil ? "Rest" : "Rest between sets"))
                    if let next = rest.plan?.next {
                        Text(L("Next: %@", next.displayName)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(GymFormat.rest(Int(left.rounded(.up))))
                        .font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                }
                Spacer()
                Button("−15") { rest.adjust(by: -15) }.buttonStyle(.glass)
                Button("+15") { rest.adjust(by: 15) }.buttonStyle(.glass)
                Button { rest.cancel() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Skip rest")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(alignment: .leading) {
                GeometryReader { geo in
                    Theme.training.opacity(0.18).frame(width: geo.size.width * (rest.total > 0 ? left / rest.total : 0))
                }
            }
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .clipShape(.rect(cornerRadius: 24))
        }
    }
}

// MARK: - Detail

/// A finished session: what was done, volume per muscle group and the Apple Watch workout.
struct GymSessionDetailView: View {
    @Environment(GymStore.self) private var gym
    @Environment(\.dismiss) private var dismiss
    var sessionID: UUID
    @State private var editing = false
    @State private var confirmDelete = false

    var body: some View {
        if let s = gym.session(sessionID) {
            DetailScaffold(title: s.displayName, accent: Theme.training) {
                VStack(spacing: 6) {
                    BigNumber(text: BodyUnits.display(kg: s.volume).formatted(.number.precision(.fractionLength(0))), unit: BodyUnits.weightUnit, size: 60)
                    Text("TOTAL VOLUME").font(.headline).tracking(2).foregroundStyle(Color.primary.opacity(0.8))
                    Text(subtitle(s)).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)

                GlassCard {
                    VStack(spacing: 0) {
                        ContributorRow(symbol: "checkmark.circle", title: "Sets done", value: "\(s.doneSetCount)")
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "repeat", title: "Total reps", value: "\(s.totalReps)")
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "list.bullet", title: "Exercises", value: "\(s.exercises.filter { !$0.doneSets.isEmpty }.count)")
                        if let d = s.duration {
                            Divider().opacity(0.4)
                            ContributorRow(symbol: "clock", title: "Duration", value: d.hoursMinutes)
                        }
                    }
                }

                LinkedWorkoutCard(session: s)

                let muscles = s.muscleVolumes
                if !muscles.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Eyebrow(text: "Per muscle group")
                            let top = max(muscles.map(\.volume).max() ?? 0, 1)
                            let topSets = Double(max(muscles.map(\.sets).max() ?? 1, 1))
                            ForEach(muscles) { m in
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(m.muscle.title.loc).font(.callout.weight(.semibold))
                                        Spacer()
                                        Text(m.volume > 0 ? L("%@ sets · %@", "\(m.sets)", GymFormat.volume(m.volume)) : L("%@ sets", "\(m.sets)"))
                                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                    GeometryReader { geo in
                                        Capsule().fill(Color.primary.opacity(0.08))
                                            .overlay(alignment: .leading) {
                                                Capsule().fill(Theme.training)
                                                    .frame(width: geo.size.width * (m.volume > 0 ? m.volume / top : Double(m.sets) / topSets))
                                            }
                                    }
                                    .frame(height: 6)
                                }
                            }
                        }
                    }
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Eyebrow(text: "Exercises")
                        ForEach(s.exercises) { e in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(e.exercise.displayName).font(.callout.weight(.semibold))
                                Text(e.sets.filter(\.done).map { "\($0.reps) × \(GymFormat.loadWithUnit($0.loadKg))" }.joined(separator: "  ·  "))
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                if e.doneSets.isEmpty { Text("Not done").font(.caption).foregroundStyle(.tertiary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                if let note = s.note {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Eyebrow(text: "Note")
                            Text(note)
                        }
                    }
                }

                Button("Delete session", role: .destructive) { confirmDelete = true }
                    .font(.subheadline)
                    .padding(.top, 8)
            }
            .toolbar { Button("Edit") { editing = true } }
            .navigationDestination(isPresented: $editing) { GymSessionLogView(sessionID: sessionID) }
            .confirmationDialog("Delete this session?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete session", role: .destructive) {
                    dismiss()
                    gym.deleteSession(sessionID)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(L("“%@” from %@ and its %@ sets will be deleted. This can't be undone.", s.displayName, s.date.dayLabel, "\(s.doneSetCount)"))
            }
        } else {
            ContentUnavailableView("Session deleted", systemImage: "trash")
        }
    }

    private func subtitle(_ s: GymSession) -> String {
        let day = s.date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        guard let end = s.end else { return day }
        return L("%@ · %@–%@", day, s.start.shortTime, end.shortTime)
    }
}

/// The Apple Watch workout matched with a session, and the controls to change or remove the link.
struct LinkedWorkoutCard: View {
    @Environment(GymStore.self) private var gym
    @Environment(MetricsStore.self) private var store
    var session: GymSession
    @State private var confirmUnlink = false

    var body: some View {
        let day = store.days.first { Calendar.current.isDate($0.date, inSameDayAs: session.date) }
        let workouts = day?.raw.workouts ?? []
        GlassCard(tint: Theme.strain[1]) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Eyebrow(text: "Apple Watch workout")
                    Spacer()
                    if !workouts.isEmpty || session.workout != nil {
                        Menu {
                            ForEach(workouts) { w in
                                Button {
                                    gym.link(session.id, to: w, day: day, isDemo: store.source == .demo)
                                } label: {
                                    let selected = session.workout?.matches(w) == true
                                    Label(L("%@ · %@–%@", w.name.loc, w.start.shortTime, w.end.shortTime), systemImage: selected ? "checkmark" : w.symbol)
                                }
                            }
                            if session.workout != nil {
                                Button("Remove link", systemImage: "xmark.circle", role: .destructive) { confirmUnlink = true }
                            }
                        } label: {
                            Text(session.workout == nil ? L("Choose") : L("Change")).font(.caption.weight(.bold))
                        }
                    }
                }
                if let w = session.workout {
                    HStack(spacing: 12) {
                        Image(systemName: w.symbol).font(.title2).frame(width: 40, height: 40)
                            .background(Theme.strain[0].opacity(0.3), in: .rect(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(w.name.loc).font(.headline)
                            Text(L("%@–%@", w.start.shortTime, w.end.shortTime)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    VStack(spacing: 0) {
                        ContributorRow(symbol: "clock", title: "Duration", value: w.duration.hoursMinutes)
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "flame", title: "Active Calories", value: w.energyKcal.map { "\(Int($0.rounded()))" } ?? "–")
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "heart", title: "Average heart rate", value: w.averageHeartRate.map { "\(Int($0.rounded()))" } ?? "–")
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "heart.fill", title: "Max heart rate", value: w.maxHeartRate.map { "\(Int($0.rounded()))" } ?? "–")
                        Divider().opacity(0.4)
                        ContributorRow(symbol: "bolt.heart", title: "Strain", value: w.strain?.oneDecimal ?? "–")
                    }
                } else if workouts.isEmpty {
                    Text("No Apple Watch workout recorded that day yet. Track your gym sessions with the Workout app on your watch and Pulsr links them here once they reach Apple Health.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text(session.workoutUnlinked ? L("Not linked. Choose the workout your watch recorded for this session.") : L("No workout matched this session automatically. Choose the one your watch recorded."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .confirmationDialog("Remove the link to this workout?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Remove link", role: .destructive) {
                gym.link(session.id, to: nil, day: nil, isDemo: store.source == .demo)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(L("“%@” stays in Apple Health; only the link from this session is removed. Automatic linking will not try again, but you can choose a workout by hand.", session.workout?.name.loc ?? ""))
        }
    }
}
