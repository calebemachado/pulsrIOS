import Foundation
import WatchConnectivity

/// Sends the profile from the iPhone to the paired Apple Watch so both score with the same
/// sleep goal, age, sex and max heart rate. Device-to-device only (WatchConnectivity) — no server.
final class ProfileSync: NSObject, WCSessionDelegate {
    static let shared = ProfileSync()

    /// Called on the main queue when the other device sends a profile.
    var onReceive: ((UserProfile) -> Void)?

    private static let key = "profile"
    private var pending: UserProfile?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Call on the main queue. Queued until the session is active; the latest profile wins.
    func send(_ profile: UserProfile) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { pending = profile; return }
        pending = nil
        guard let data = try? JSONEncoder().encode(profile) else { return }
        try? session.updateApplicationContext([Self.key: data])
    }

    private func receive(_ context: [String: Any]) {
        guard let data = context[Self.key] as? Data,
              let profile = try? JSONDecoder().decode(UserProfile.self, from: data) else { return }
        DispatchQueue.main.async { self.onReceive?(profile) }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        #if os(watchOS)
        receive(session.receivedApplicationContext)   // whatever the phone sent while the watch app was closed
        #endif
        DispatchQueue.main.async {
            if let pending = self.pending { self.send(pending) }
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receive(applicationContext)
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }   // user switched watches
    #endif
}
