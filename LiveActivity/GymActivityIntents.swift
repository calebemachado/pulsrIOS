import AppIntents
import Foundation

// The Live Activity buttons. The widget extension needs the types to draw `Button(intent:)`; as
// `LiveActivityIntent`s they always run in the app's process, which does the work and updates the
// activity. In the extension `perform` is never called, so it compiles to a no-op there.

struct CompleteSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Complete set"
    static let description = IntentDescription("Marks the current set done and starts the rest.")
    static let isDiscoverable = false

    @Parameter(title: "Session")
    var sessionID: String

    init() {}
    init(sessionID: UUID) { self.sessionID = sessionID.uuidString }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        if let id = UUID(uuidString: sessionID) {
            await GymActivityController.shared.completeCurrentSet(session: id)
            await GymActivityController.shared.syncNow()
        }
        #endif
        return .result()
    }
}

struct AddRestTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add 15 seconds"
    static let description = IntentDescription("Adds 15 seconds to the rest.")
    static let isDiscoverable = false

    @Parameter(title: "Session")
    var sessionID: String

    init() {}
    init(sessionID: UUID) { self.sessionID = sessionID.uuidString }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await GymActivityController.shared.addToRest(15)
        await GymActivityController.shared.syncNow()
        #endif
        return .result()
    }
}

struct SkipRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip rest"
    static let description = IntentDescription("Ends the rest now.")
    static let isDiscoverable = false

    @Parameter(title: "Session")
    var sessionID: String

    init() {}
    init(sessionID: UUID) { self.sessionID = sessionID.uuidString }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await GymActivityController.shared.skipRest()
        await GymActivityController.shared.syncNow()
        #endif
        return .result()
    }
}
