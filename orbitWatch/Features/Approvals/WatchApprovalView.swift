import SwiftUI

/// The card that stops a dangerous command: the point of the watch client. Two taps at most, and the
/// turn on the host carries on without reaching for the phone.
///
/// A 46 mm wrist fits about ten lines of text, so the card leads with the command and the risk, keeps
/// allow-once and deny as the plain buttons, and hides the rarer answers behind "More".
struct WatchApprovalView: View {
    let live: LiveChat
    let approval: HermesApproval

    @Environment(\.dismiss) private var dismiss
    /// The rarer answers stay folded until asked for: `Menu` does not exist on watchOS, and a card
    /// with five buttons does not fit a wrist anyway.
    @State private var showMore = false

    var body: some View {
        List {
            Section {
                Text(approval.headline)
                    .font(.system(size: 13, design: .monospaced))
                    .lineLimit(3)
                if let risk = approval.risk, !risk.isEmpty {
                    Label(risk, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
            } header: {
                Label(approval.kind == "command" ? "Needs approval" : "Asks for access",
                      systemImage: "lock.shield")
                    .font(.system(size: 11))
            } footer: {
                if !approval.description.isEmpty, approval.description != approval.headline {
                    Text(approval.description).font(.system(size: 10)).lineLimit(2)
                }
            }

            Section {
                if offers("once") {
                    Button { answer("once") } label: { Label("Allow once", systemImage: "checkmark") }
                }
                Button(role: .destructive) { answer("deny") } label: { Label("Deny", systemImage: "xmark") }
                if showMore {
                    if offers("always") {
                        Button { answer("always") } label: { Label("Always allow", systemImage: "checkmark.circle") }
                    }
                    if offers("session") {
                        Button { answer("session") } label: { Label("This session", systemImage: "clock") }
                    }
                    Button { dismiss() } label: { Label("Later", systemImage: "clock.arrow.circlepath") }
                } else {
                    Button { showMore = true } label: { Label("More", systemImage: "ellipsis") }
                }
            } footer: {
                // Nothing settles the turn until one of the answers above is tapped.
                Text("The agent waits until you answer.").font(.system(size: 10))
            }
        }
    }

    private func offers(_ choice: String) -> Bool { approval.choices.contains(choice) }

    private func answer(_ choice: String) {
        live.respond(to: choice)
    }
}
