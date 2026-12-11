import Foundation
import WatchConnectivity

/// The phone's half of the pairing: the server address and credentials are typed once on the iPhone
/// and mirrored here, because a wrist is a terrible place to type a password.
///
/// Nothing secret is kept in the application context: `updateApplicationContext` payloads are
/// encrypted in transit by the paired-device link and are only readable by this watch app, so the
/// password rides along the same way the phone keeps it — in the Keychain on both ends.
@MainActor
final class WatchLink: NSObject {
    static let shared = WatchLink()

    private var link: WCSession?

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        link = session
    }

    /// Asks the phone for the server settings, for when the first sync happened before install.
    func requestSetup() {
        guard let link, link.activationState == .activated, link.isCompanionAppInstalled else { return }
        link.sendMessage(["want": "setup"], replyHandler: { reply in
            Task { @MainActor in Self.shared.apply(reply) }
        }, errorHandler: nil)
    }

    /// Writes what the phone sent into the shared client, which stores it the usual way.
    fileprivate func apply(_ payload: [String: Any]) {
        let client = HermesClient.shared
        var changed = false
        if let address = payload["address"] as? String, !address.isEmpty, address != client.address {
            client.address = address
            changed = true
        }
        if let username = payload["username"] as? String, username != client.username {
            client.username = username
            changed = true
        }
        if let password = payload["password"] as? String, !password.isEmpty, password != client.password {
            client.password = password
            changed = true
        }
        if let id = payload["cfid"] as? String, id != client.accessClientID {
            client.accessClientID = id
            changed = true
        }
        if let secret = payload["cfsecret"] as? String, secret != client.accessClientSecret {
            client.accessClientSecret = secret
            changed = true
        }
        guard changed || client.state == .disconnected else { return }
        Task { await client.connect() }
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in Self.shared.requestSetup() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in Self.shared.apply(applicationContext) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in Self.shared.apply(message) }
        replyHandler(["ok": true])
    }
}
