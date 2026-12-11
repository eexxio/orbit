import WatchKit

/// Wrist feedback. Deliberately tiny: a notification tap when the agent needs an answer, a light tap
/// when a reply lands. The rest of the app never buzzes.
enum WatchHaptics {
    static func notify() {
        WKInterfaceDevice.current().play(.notification)
    }

    static func tap() {
        WKInterfaceDevice.current().play(.click)
    }
}
