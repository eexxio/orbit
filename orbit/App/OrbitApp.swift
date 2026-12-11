import SwiftUI

@main struct OrbitApp: App {

    @AppStorage(AppearanceKey.accent) private var accent = Accent.mono
    @AppStorage(AppearanceKey.theme) private var theme = Theme.system

    init() {
        // The paired watch gets the server settings from here; see PhoneWatchLink.
        PhoneWatchLink.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(accent.color)
                .preferredColorScheme(theme.colorScheme)
        }
    }
}
