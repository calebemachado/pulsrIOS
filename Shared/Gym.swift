import Foundation

// MARK: - Exercises

enum MuscleGroup: String, Codable, CaseIterable, Identifiable, Hashable {
    case chest, back, shoulders, biceps, triceps, legs, glutes, core, cardio, other
    var id: String { rawValue }

    /// English; shown with `.loc`.
    var title: String {
        switch self {
        case .chest: "Chest"
        case .back: "Back"
        case .shoulders: "Shoulders"
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .legs: "Legs"
        case .glutes: "Glutes"
        case .core: "Core"
        case .cardio: "Cardio"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .chest: "figure.strengthtraining.traditional"
        case .back: "figure.rower"
        case .shoulders: "figure.arms.open"
        case .biceps: "dumbbell"
        case .triceps: "dumbbell.fill"
        case .legs: "figure.step.training"
        case .glutes: "figure.cross.training"
        case .core: "figure.core.training"
        case .cardio: "figure.run"
        case .other: "figure.mixed.cardio"
        }
    }
}

struct Exercise: Codable, Hashable, Identifiable {
    var id: String
    /// Catalogue entries keep their English name (it is the localization key); custom ones keep what the user typed.
    var name: String
    var muscle: MuscleGroup

    var isCustom: Bool { id.hasPrefix("custom.") }
    var displayName: String { isCustom ? name : name.loc }

    static func custom(_ name: String, muscle: MuscleGroup) -> Exercise {
        Exercise(id: "custom." + UUID().uuidString, name: name, muscle: muscle)
    }
}

enum ExerciseCatalog {
    static let all: [Exercise] = {
        let groups: [(MuscleGroup, [(String, String)])] = [
            (.chest, [("bench_press", "Bench Press"), ("incline_bench_press", "Incline Bench Press"),
                      ("decline_bench_press", "Decline Bench Press"), ("dumbbell_bench_press", "Dumbbell Bench Press"),
                      ("incline_dumbbell_press", "Incline Dumbbell Press"), ("machine_chest_press", "Machine Chest Press"),
                      ("dumbbell_fly", "Dumbbell Fly"), ("cable_crossover", "Cable Crossover"), ("pec_deck", "Pec Deck"),
                      ("push_up", "Push-up"), ("chest_dip", "Chest Dip")]),
            (.back, [("deadlift", "Deadlift"), ("pull_up", "Pull-up"), ("lat_pulldown", "Lat Pulldown"),
                     ("barbell_row", "Barbell Row"), ("dumbbell_row", "One-Arm Dumbbell Row"), ("seated_cable_row", "Seated Cable Row"),
                     ("t_bar_row", "T-Bar Row"), ("straight_arm_pulldown", "Straight-Arm Pulldown"), ("back_extension", "Back Extension")]),
            (.shoulders, [("overhead_press", "Overhead Press"), ("dumbbell_shoulder_press", "Dumbbell Shoulder Press"),
                          ("lateral_raise", "Lateral Raise"), ("front_raise", "Front Raise"), ("rear_delt_fly", "Rear Delt Fly"),
                          ("face_pull", "Face Pull"), ("upright_row", "Upright Row"), ("shrug", "Shrug")]),
            (.biceps, [("barbell_curl", "Barbell Curl"), ("dumbbell_curl", "Dumbbell Curl"), ("hammer_curl", "Hammer Curl"),
                       ("preacher_curl", "Preacher Curl"), ("concentration_curl", "Concentration Curl"), ("cable_curl", "Cable Curl")]),
            (.triceps, [("triceps_pushdown", "Triceps Pushdown"), ("overhead_triceps_extension", "Overhead Triceps Extension"),
                        ("skull_crusher", "Skull Crusher"), ("close_grip_bench_press", "Close-Grip Bench Press"),
                        ("triceps_dip", "Triceps Dip"), ("triceps_kickback", "Triceps Kickback")]),
            (.legs, [("back_squat", "Back Squat"), ("front_squat", "Front Squat"), ("hack_squat", "Hack Squat"), ("leg_press", "Leg Press"),
                     ("leg_extension", "Leg Extension"), ("lying_leg_curl", "Lying Leg Curl"), ("seated_leg_curl", "Seated Leg Curl"),
                     ("romanian_deadlift", "Romanian Deadlift"), ("bulgarian_split_squat", "Bulgarian Split Squat"),
                     ("walking_lunge", "Walking Lunge"), ("hip_adduction", "Hip Adduction Machine"),
                     ("standing_calf_raise", "Standing Calf Raise"), ("seated_calf_raise", "Seated Calf Raise")]),
            (.glutes, [("hip_thrust", "Hip Thrust"), ("glute_bridge", "Glute Bridge"), ("cable_kickback", "Cable Kickback"),
                       ("hip_abduction", "Hip Abduction Machine"), ("sumo_deadlift", "Sumo Deadlift")]),
            (.core, [("plank", "Plank"), ("crunch", "Crunch"), ("hanging_leg_raise", "Hanging Leg Raise"),
                     ("cable_crunch", "Cable Crunch"), ("russian_twist", "Russian Twist"), ("ab_wheel", "Ab Wheel Rollout")]),
            (.cardio, [("treadmill", "Treadmill"), ("stationary_bike", "Stationary Bike"), ("rowing_machine", "Rowing Machine"),
                       ("elliptical", "Elliptical Trainer"), ("stair_climber", "Stair Climber"), ("jump_rope", "Jump Rope")]),
        ]
        return groups.flatMap { group, list in list.map { Exercise(id: $0.0, name: $0.1, muscle: group) } }
    }()
}

// MARK: - Routines (templates)

struct PlannedExercise: Codable, Hashable, Identifiable {
    var id = UUID()
    var exercise: Exercise
    var sets = 3
    var reps = 10
    var loadKg: Double?
    var restSeconds = 90
}

/// Seconds to rest between two exercises unless the routine says otherwise.
let defaultRestBetweenExercises = 120

struct WorkoutRoutine: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var exercises: [PlannedExercise] = []
    /// Optional so routines saved before this existed still decode; read it through `restBetweenExercises`.
    var restBetweenExercisesSeconds: Int?

    /// Rest after the last set of an exercise, before the next one. 0 turns it off.
    var restBetweenExercises: Int {
        get { restBetweenExercisesSeconds ?? defaultRestBetweenExercises }
        set { restBetweenExercisesSeconds = newValue }
    }

    var muscles: [MuscleGroup] {
        var seen: [MuscleGroup] = []
        for e in exercises where !seen.contains(e.exercise.muscle) { seen.append(e.exercise.muscle) }
        return seen
    }
}

// MARK: - Logged sessions

struct PerformedSet: Codable, Hashable, Identifiable {
    var id = UUID()
    var reps: Int
    var loadKg: Double?
    var done = false
    var completedAt: Date?

    var volume: Double { Double(reps) * (loadKg ?? 0) }
}

struct SessionExercise: Codable, Hashable, Identifiable {
    var id = UUID()
    var exercise: Exercise
    var sets: [PerformedSet]
    var restSeconds: Int

    var doneSets: [PerformedSet] { sets.filter(\.done) }
    var volume: Double { doneSets.map(\.volume).reduce(0, +) }
    var isComplete: Bool { !sets.isEmpty && sets.allSatisfy(\.done) }
}

/// Which rest follows a set.
struct RestPlan: Equatable {
    enum Kind: Equatable { case betweenSets, betweenExercises }
    var kind: Kind
    var seconds: Int
    /// The exercise that comes next (between exercises only).
    var next: Exercise?
}

/// A snapshot of the Apple Watch workout a session was matched with. Linked by its start and end
/// (Health hands out a new id on every read), and the numbers are copied so history still renders
/// once Health no longer returns that day.
struct LinkedWorkout: Codable, Hashable {
    var name: String
    var symbol: String
    var start: Date
    var end: Date
    var energyKcal: Double?
    var averageHeartRate: Double?
    var maxHeartRate: Double?
    var strain: Double?
    var isManual = false
    var isDemo = false

    var duration: TimeInterval { end.timeIntervalSince(start) }

    func matches(_ w: WorkoutSummary) -> Bool {
        abs(w.start.timeIntervalSince(start)) < 1 && abs(w.end.timeIntervalSince(end)) < 1
    }

    init(_ w: WorkoutSummary, heartRate: [HeartRatePoint], strain: Double?, isManual: Bool = false, isDemo: Bool = false) {
        name = w.name
        symbol = w.symbol
        start = w.start
        end = w.end
        energyKcal = w.energyKcal
        let inside = heartRate.filter { $0.date >= w.start && $0.date <= w.end }.map(\.bpm)
        averageHeartRate = inside.isEmpty ? nil : inside.reduce(0, +) / Double(inside.count)
        maxHeartRate = inside.max()
        self.strain = strain
        self.isManual = isManual
        self.isDemo = isDemo
    }
}

struct MuscleVolume: Hashable, Identifiable {
    var id: MuscleGroup { muscle }
    var muscle: MuscleGroup
    var sets: Int
    var volume: Double   // kg
}

struct GymSession: Codable, Hashable, Identifiable {
    var id = UUID()
    var date: Date               // start of the calendar day it was trained
    var start: Date
    var end: Date?               // nil while in progress
    var routineID: UUID?
    var routineName: String      // snapshot, so renaming or deleting the routine keeps history intact
    /// Snapshot of the routine's rest between exercises; nil on sessions saved before it existed.
    var restBetweenExercisesSeconds: Int?
    var exercises: [SessionExercise]
    var note: String?
    var workout: LinkedWorkout?
    /// The user removed the link by hand: automatic matching leaves this session alone.
    var workoutUnlinked = false
    var updatedAt = Date.now

    var isFinished: Bool { end != nil }
    var restBetweenExercises: Int { restBetweenExercisesSeconds ?? defaultRestBetweenExercises }
    var displayName: String { routineName.isEmpty ? L("Free workout") : routineName }
    var volume: Double { exercises.map(\.volume).reduce(0, +) }
    var doneSetCount: Int { exercises.map { $0.doneSets.count }.reduce(0, +) }
    var setCount: Int { exercises.map(\.sets.count).reduce(0, +) }
    var totalReps: Int { exercises.flatMap(\.doneSets).map(\.reps).reduce(0, +) }
    var duration: TimeInterval? { end.map { $0.timeIntervalSince(start) } }

    /// Done sets and volume per muscle group, biggest volume first (then most sets).
    var muscleVolumes: [MuscleVolume] {
        var byMuscle: [MuscleGroup: MuscleVolume] = [:]
        for e in exercises where !e.doneSets.isEmpty {
            byMuscle[e.exercise.muscle, default: MuscleVolume(muscle: e.exercise.muscle, sets: 0, volume: 0)].sets += e.doneSets.count
            byMuscle[e.exercise.muscle]?.volume += e.volume
        }
        let order = MuscleGroup.allCases
        return byMuscle.values.sorted {
            if $0.volume != $1.volume { return $0.volume > $1.volume }
            if $0.sets != $1.sets { return $0.sets > $1.sets }
            return order.firstIndex(of: $0.muscle)! < order.firstIndex(of: $1.muscle)!
        }
    }

    /// A new session from a routine. Each exercise gets the routine's number of sets; reps and load come
    /// from what was actually done for that exercise last time (set by set), or the routine's targets.
    static func make(from routine: WorkoutRoutine?, day: Date, start: Date, previous: GymSession?,
                     calendar: Calendar = .current) -> GymSession {
        let exercises = (routine?.exercises ?? []).map { planned -> SessionExercise in
            let last = previous?.exercises.first { $0.exercise.id == planned.exercise.id }?.doneSets ?? []
            let sets = (0..<max(planned.sets, 1)).map { i -> PerformedSet in
                let p = last.isEmpty ? nil : last[min(i, last.count - 1)]
                return PerformedSet(reps: p?.reps ?? planned.reps, loadKg: p?.loadKg ?? planned.loadKg)
            }
            return SessionExercise(exercise: planned.exercise, sets: sets, restSeconds: planned.restSeconds)
        }
        return GymSession(date: calendar.startOfDay(for: day), start: start, routineID: routine?.id,
                          routineName: routine?.name ?? "", restBetweenExercisesSeconds: routine?.restBetweenExercises,
                          exercises: exercises)
    }

    /// The rest to take now that a set of `exerciseID` was marked done. When that set was the last one of
    /// its exercise and another exercise is still to do, it is the rest between exercises (nil if the
    /// routine turned it off); with no exercise left to do, nothing; otherwise the exercise's own rest.
    func restAfterCompletingSet(inExercise exerciseID: UUID) -> RestPlan? {
        guard let i = exercises.firstIndex(where: { $0.id == exerciseID }) else { return nil }
        let e = exercises[i]
        if e.isComplete {
            guard let next = nextUnfinishedExercise(after: i) else { return nil }
            let seconds = restBetweenExercises
            return seconds > 0 ? RestPlan(kind: .betweenExercises, seconds: seconds, next: exercises[next].exercise) : nil
        }
        return e.restSeconds > 0 ? RestPlan(kind: .betweenSets, seconds: e.restSeconds, next: nil) : nil
    }

    /// The first exercise after `index` that is not complete, wrapping to the ones before it.
    func nextUnfinishedExercise(after index: Int) -> Int? {
        let order = Array(exercises.indices.filter { $0 > index }) + Array(exercises.indices.filter { $0 < index })
        return order.first { !exercises[$0].isComplete }
    }

    /// Where a set sits in `exercises`: the exercise's index and the set's index inside it.
    struct SetPosition: Equatable {
        var exercise: Int
        var set: Int
    }

    /// The set to do now: the first one not done in the exercise of the most recently completed set,
    /// or, once that exercise is complete, in the next exercise with a set left (wrapping like
    /// `nextUnfinishedExercise`). With nothing done yet it is the first set left in the session; with
    /// everything done, nil.
    var currentSet: SetPosition? {
        func hasSetLeft(_ i: Int) -> Bool { exercises[i].sets.contains { !$0.done } }
        let exercise: Int?
        if let last = lastCompletedSet?.exercise {
            let order = [last] + exercises.indices.filter { $0 > last } + exercises.indices.filter { $0 < last }
            exercise = order.first(where: hasSetLeft)
        } else {
            exercise = exercises.indices.first(where: hasSetLeft)
        }
        guard let exercise, let set = exercises[exercise].sets.firstIndex(where: { !$0.done }) else { return nil }
        return SetPosition(exercise: exercise, set: set)
    }

    /// The set completed most recently (the later one in the list on a tie), if any.
    var lastCompletedSet: SetPosition? {
        var best: (position: SetPosition, at: Date)?
        for (i, e) in exercises.enumerated() {
            for (k, set) in e.sets.enumerated() where set.done {
                let at = set.completedAt ?? .distantPast
                if best == nil || at >= best!.at { best = (SetPosition(exercise: i, set: k), at) }
            }
        }
        return best?.position
    }

    /// The most recent finished session of a routine.
    static func last(of routineID: UUID, in sessions: [GymSession]) -> GymSession? {
        sessions.filter { $0.routineID == routineID && $0.isFinished }.max { $0.start < $1.start }
    }

    /// Adds or updates a session that arrived from the other device. The newer snapshot wins, so the
    /// same delivery twice (or an older one arriving late) changes nothing. The link to the Apple Watch
    /// workout and the note are kept from the phone's copy, since the watch never sets them.
    static func merging(_ sessions: [GymSession], with incoming: GymSession) -> [GymSession] {
        var out = sessions
        if let i = out.firstIndex(where: { $0.id == incoming.id }) {
            guard incoming.updatedAt > out[i].updatedAt else { return sessions }
            var merged = incoming
            merged.workout = out[i].workout
            merged.workoutUnlinked = out[i].workoutUnlinked
            merged.note = incoming.note ?? out[i].note
            out[i] = merged
        } else {
            out.append(incoming)
        }
        return out.sorted { $0.start < $1.start }
    }
}

// MARK: - Matching with the Apple Watch workout

enum WorkoutMatcher {
    /// Sessions without an end time are treated as an hour long.
    static let assumedDuration: TimeInterval = 3600

    /// The workout on the session's day that overlaps it the most; failing that, the strength workout
    /// closest to it in time that day; otherwise nil.
    static func bestMatch(for session: GymSession, in workouts: [WorkoutSummary], calendar: Calendar = .current) -> WorkoutSummary? {
        let start = session.start, end = max(session.end ?? start.addingTimeInterval(assumedDuration), start)
        let sameDay = workouts.filter { calendar.isDate($0.start, inSameDayAs: session.date) }
        func overlap(_ w: WorkoutSummary) -> TimeInterval { min(end, w.end).timeIntervalSince(max(start, w.start)) }
        if let best = sameDay.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 { return best }
        func gap(_ w: WorkoutSummary) -> TimeInterval { max(w.start.timeIntervalSince(end), start.timeIntervalSince(w.end), 0) }
        return sameDay.filter(\.isStrength).min { gap($0) < gap($1) }
    }

    /// Links finished, unlinked sessions to the workout the watch recorded that day, and refreshes the
    /// numbers of linked ones that are still in `days`. Demo links never stick to real data: back on
    /// Health they are dropped and matched again, while demo mode leaves real links alone.
    static func relinked(_ sessions: [GymSession], days: [DayScores], isDemo: Bool, calendar: Calendar = .current) -> [GymSession] {
        sessions.map { session in
            guard session.isFinished,
                  let day = days.first(where: { calendar.isDate($0.date, inSameDayAs: session.date) }) else { return session }
            var s = session
            if let link = s.workout {
                if link.isDemo != isDemo {
                    guard link.isDemo else { return s }
                    s.workout = nil
                } else {
                    guard let w = day.raw.workouts.first(where: link.matches) else { return s }
                    s.workout = refreshed(link, with: w, day: day)
                    return s
                }
            }
            guard !s.workoutUnlinked, let w = bestMatch(for: s, in: day.raw.workouts, calendar: calendar) else { return s }
            s.workout = link(w, day: day, isDemo: isDemo)
            return s
        }
    }

    static func link(_ w: WorkoutSummary, day: DayScores, isDemo: Bool, isManual: Bool = false) -> LinkedWorkout {
        LinkedWorkout(w, heartRate: day.raw.heartRate, strain: day.hasHeartRate ? day.workoutStrain[w.id] : nil,
                      isManual: isManual, isDemo: isDemo)
    }

    /// Heart rate (and so strain) is only loaded for recent days; numbers captured earlier are kept.
    private static func refreshed(_ link: LinkedWorkout, with w: WorkoutSummary, day: DayScores) -> LinkedWorkout {
        var fresh = Self.link(w, day: day, isDemo: link.isDemo, isManual: link.isManual)
        fresh.averageHeartRate = fresh.averageHeartRate ?? link.averageHeartRate
        fresh.maxHeartRate = fresh.maxHeartRate ?? link.maxHeartRate
        fresh.strain = fresh.strain ?? link.strain
        return fresh
    }
}

// MARK: - Formatting

enum GymFormat {
    /// A load in the user's unit, without the unit: "60", "62.5".
    static func load(_ kg: Double) -> String {
        BodyUnits.display(kg: kg).formatted(.number.precision(.fractionLength(0...1)))
    }

    static func loadWithUnit(_ kg: Double?) -> String {
        guard let kg, kg > 0 else { return L("Bodyweight") }
        return load(kg) + " " + BodyUnits.weightUnit
    }

    static func kg(fromDisplay value: Double) -> Double { BodyUnits.usesPounds ? value / 2.2046226218 : value }

    static func volume(_ kg: Double) -> String {
        BodyUnits.display(kg: kg).formatted(.number.precision(.fractionLength(0))) + " " + BodyUnits.weightUnit
    }

    /// "1:30"
    static func rest(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }

    /// What a finished exercise looks like when collapsed: "4 sets · 10 × 80 kg", or the volume (or the
    /// reps) when the sets differ.
    static func summary(_ e: SessionExercise) -> String {
        let done = e.doneSets
        guard let first = done.first else { return L("Not done") }
        let n = "\(done.count)"
        if done.allSatisfy({ $0.reps == first.reps && $0.loadKg == first.loadKg }) {
            return first.loadKg.map { $0 > 0 } == true
                ? L("%@ sets · %@ × %@", n, "\(first.reps)", loadWithUnit(first.loadKg))
                : L("%@ sets · %@ reps", n, "\(first.reps)")
        }
        return e.volume > 0 ? L("%@ sets · %@", n, volume(e.volume))
                            : L("%@ sets · %@ reps", n, "\(done.map(\.reps).reduce(0, +))")
    }

    /// "4 × 10 · 60 kg · 1:30"
    static func plan(_ p: PlannedExercise) -> String {
        "\(p.sets) × \(p.reps) · \(loadWithUnit(p.loadKg)) · \(rest(p.restSeconds))"
    }
}
