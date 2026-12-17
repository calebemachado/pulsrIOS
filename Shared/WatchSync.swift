import Foundation
import WatchConnectivity

/// The app's only WatchConnectivity delegate. Device-to-device only — no server.
///
/// iPhone → watch: the profile (so both score with the same sleep goal, age, sex and max heart rate)
/// and the gym routines, as application context. The system keeps only the latest context, and each
/// update replaces it whole, so every send carries every key.
/// The "rest timer alerts" setting travels in that same context (never replacing the other keys).
/// Watch → iPhone: gym sessions logged on the watch, and the setting when it is changed there, as queued
/// user-info transfers that arrive even when the phone app is not running.
final class WatchSync: NSObject, WCSessionDelegate {
    static let shared = WatchSync()

    // Called on the main queue.
    var onProfile: ((UserProfile) -> Void)?
    var onRoutines: (([WorkoutRoutine]) -> Void)?
    /// The "rest timer alerts" setting changed on the other device.
    var onRestAlerts: ((Bool) -> Void)?
    /// Sessions that arrive before anyone listens are held until this is set.
    var onSession: ((GymSession) -> Void)? {
        didSet {
            guard let onSession, !inbox.isEmpty else { return }
            let held = inbox
            inbox = []
            held.forEach(onSession)
        }
    }

    private enum Key {
        static let profile = "profile", routines = "routines", session = "gymSession", sessionID = "gymSessionID"
        static let restAlerts = "restAlerts"
    }

    // Main queue only.
    private var context: [String: Any] = [:]
    private var contextPending = false
    private var transfersPending: [GymSession] = []
    private var inbox: [GymSession] = []
    private var restAlertsPending: Bool?

    func activate() {
        guard WCSession.isSupported(), WCSession.default.delegate == nil else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Sending (call on the main queue)

    func send(_ profile: UserProfile) { setContext(Key.profile, try? JSONEncoder().encode(profile)) }

    func send(routines: [WorkoutRoutine]) { setContext(Key.routines, try? JSONEncoder().encode(routines)) }

    /// The phone puts the setting in the application context (next to the other keys); the watch has no
    /// context to send, so it queues a user-info transfer and only the latest one is kept.
    func send(restAlerts enabled: Bool) {
        #if os(iOS)
        setContext(Key.restAlerts, enabled)
        #else
        guard WCSession.isSupported() else { return }
        let wc = WCSession.default
        guard wc.activationState == .activated else { restAlertsPending = enabled; return }
        for t in wc.outstandingUserInfoTransfers where t.userInfo[Key.restAlerts] != nil { t.cancel() }
        wc.transferUserInfo([Key.restAlerts: enabled])
        #endif
    }

    /// Queues the latest snapshot of a session for the phone, replacing older snapshots still waiting.
    func send(session: GymSession) {
        guard WCSession.isSupported() else { return }
        let wc = WCSession.default
        guard wc.activationState == .activated else {
            transfersPending.removeAll { $0.id == session.id }
            transfersPending.append(session)
            return
        }
        guard let data = try? JSONEncoder().encode(session) else { return }
        for t in wc.outstandingUserInfoTransfers where (t.userInfo[Key.sessionID] as? String) == session.id.uuidString { t.cancel() }
        wc.transferUserInfo([Key.session: data, Key.sessionID: session.id.uuidString])
    }

    private func setContext(_ key: String, _ value: Any?) {
        guard let value else { return }
        context[key] = value
        pushContext()
    }

    private func pushContext() {
        guard WCSession.isSupported() else { return }
        let wc = WCSession.default
        guard wc.activationState == .activated else { contextPending = true; return }
        contextPending = false
        // Keys not set since launch keep their last sent value, so one update never wipes another.
        let merged = wc.applicationContext.merging(context) { _, new in new }
        try? wc.updateApplicationContext(merged)
    }

    // MARK: Receiving

    private func receive(_ context: [String: Any]) {
        let profile = (context[Key.profile] as? Data).flatMap { try? JSONDecoder().decode(UserProfile.self, from: $0) }
        let routines = (context[Key.routines] as? Data).flatMap { try? JSONDecoder().decode([WorkoutRoutine].self, from: $0) }
        let restAlerts = context[Key.restAlerts] as? Bool
        DispatchQueue.main.async {
            if let profile { self.onProfile?(profile) }
            if let routines { self.onRoutines?(routines) }
            if let restAlerts { self.onRestAlerts?(restAlerts) }
        }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        #if os(watchOS)
        receive(session.receivedApplicationContext)   // whatever the phone sent while the watch app was closed
        #endif
        DispatchQueue.main.async {
            if self.contextPending { self.pushContext() }
            let pending = self.transfersPending
            self.transfersPending = []
            pending.forEach(self.send(session:))
            if let enabled = self.restAlertsPending {
                self.restAlertsPending = nil
                self.send(restAlerts: enabled)
            }
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receive(applicationContext)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let enabled = userInfo[Key.restAlerts] as? Bool {
            DispatchQueue.main.async { self.onRestAlerts?(enabled) }
            return
        }
        guard let data = userInfo[Key.session] as? Data,
              let s = try? JSONDecoder().decode(GymSession.self, from: data) else { return }
        DispatchQueue.main.async {
            if let onSession = self.onSession { onSession(s) } else { self.inbox.append(s) }
        }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }   // user switched watches
    #endif
}
