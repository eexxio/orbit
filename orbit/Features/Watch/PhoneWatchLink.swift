import Foundation
import WatchConnectivity

/// The iPhone's half of the watch pairing: whenever orbit knows a server and is signed in, the watch
/// gets the same settings, so the wrist never asks for a password.
///
/// The payload holds the password, which is why it only ever travels over the paired-device link
/// (`updateApplicationContext` / `sendMessage`) and is never written to defaults or logged.
@MainActor
final class PhoneWatchLink: NSObject {
    static let shared = PhoneWatchLink()

    private var link: WCSession?

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        link = session
    }

    /// Pushes the current settings to the watch, quietly failing when none is paired.
    func push() {
        guard let link, link.activationState == .activated else { return }
        let payload = Self.payload()
        try? link.updateApplicationContext(payload)
        if link.isReachable {
            link.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    private static func payload() -> [String: Any] {
        let client = HermesClient.shared
        return ["address": client.address, "username": client.username, "password": client.password,
                "cfid": client.accessClientID, "cfsecret": client.accessClientSecret]
    }
}

extension PhoneWatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in Self.shared.push() }
    }

    /// The watch asking for the settings, typically right after it is installed.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in replyHandler(Self.payload()) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // A watch was swapped: start over so the new one gets the settings.
        Task { @MainActor in Self.shared.activate() }
    }
}
