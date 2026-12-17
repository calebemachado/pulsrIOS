import ActivityKit
import Foundation

/// The Live Activity of a gym session in progress (Dynamic Island and Lock Screen). Compiled into the
/// app, which fills it, and into the widget extension, which draws it.
///
/// Text that comes from the session (exercise names, targets, the summary numbers) is stored already
/// localized and formatted by the app, so the user's weight unit and custom exercise names come out
/// right; the extension localizes only its own fixed labels.
struct GymActivityAttributes: ActivityAttributes {
    var sessionID: UUID
    var routineName: String

    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable {
            /// A set to do: `current` is that set.
            case working
            /// Resting: `current` is the set just completed, `next` the one after the rest.
            case resting
            /// The rest just ended (or was skipped): `current` is the set to do now.
            case go
            /// The session is finished: `summary` holds the numbers.
            case finished
        }

        enum RestKind: String, Codable, Hashable { case betweenSets, betweenExercises }

        /// One set of one exercise, as the island shows it.
        struct SetInfo: Codable, Hashable {
            var exercise: String
            /// 0-based index of the set inside its exercise.
            var index: Int
            /// One flag per set of the exercise: the segments of the ring.
            var done: [Bool]
            /// "10 × 80 kg", or "12 reps" without a load.
            var target: String

            var number: Int { index + 1 }
            var count: Int { done.count }
        }

        struct Rest: Codable, Hashable {
            var start: Date
            var end: Date
            var kind: RestKind
        }

        struct Summary: Codable, Hashable {
            var setsDone: Int
            var setsTotal: Int
            /// "5,576 kg"
            var volume: String
            var minutes: Int
        }

        var phase: Phase
        /// Nil while working means every set is done but the session is not finished yet.
        var current: SetInfo?
        /// Resting only: the set that comes after the rest (nil when nothing is left).
        var next: SetInfo?
        var sessionStart: Date
        var rest: Rest?
        var summary: Summary?
    }
}

/// Opening the app from the activity: `pulsr://gym/session/<id>`.
enum GymActivityLink {
    static let scheme = "pulsr"

    static func url(for sessionID: UUID) -> URL {
        URL(string: "\(scheme)://gym/session/\(sessionID.uuidString)")!
    }

    static func sessionID(from url: URL) -> UUID? {
        guard url.scheme == scheme, url.host == "gym" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2, parts[0] == "session" else { return nil }
        return UUID(uuidString: parts[1])
    }
}
