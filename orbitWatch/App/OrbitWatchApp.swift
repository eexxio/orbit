import SwiftUI

@main
struct OrbitWatchApp: App {
    init() {
        // The one switch between the two clients: the watch takes the host's dangerous-command
        // questions, so an approval card can be answered without reaching for the phone.
        HermesClient.shared.answersApprovals = true
        WatchLink.shared.activate()
    }

    var body: some Scene {
        WindowGroup { WatchRootView() }
    }
}
