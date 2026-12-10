import SwiftUI

/// The card that stops a dangerous command: the point of the watch client. Three taps at most, and
/// the turn on the host carries on without reaching for the phone.
struct WatchApprovalView: View {
    let live: LiveChat
    let approval: HermesApproval

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                Text(approval.headline)
                    .font(.system(size: 13, design: .monospaced))
                    .lineLimit(4)
                if !approval.description.isEmpty, approval.description != approval.headline {
                    Text(approval.description).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } header: {
                Label(approval.kind == "command" ? "Needs approval" : "Asks for access", systemImage: "lock.shield")
                    .font(.system(size: 11))
            }

            if let risk = approval.risk, !risk.isEmpty {
                Text(risk).font(.system(size: 11)).foregroundStyle(.orange)
            }

            Section {
                if offers("once") {
                    Button { answer("once") } label: { Label("Allow once", systemImage: "checkmark") }
                }
                if offers("always") {
                    Button { answer("always") } label: { Label("Always", systemImage: "checkmark.circle") }
                }
                if offers("session") {
                    Button { answer("session") } label: { Label("This session", systemImage: "clock") }
                }
                Button(role: .destructive) { answer("deny") } label: { Label("Deny", systemImage: "xmark") }
                Button { dismiss() } label: { Label("Later", systemImage: "clock.arrow.circlepath") }
            } footer: {
                // Nothing settles the turn until one of the answers above is tapped.
                Text("The agent waits until you answer.").font(.system(size: 11))
            }
        }
    }

    private func offers(_ choice: String) -> Bool { approval.choices.contains(choice) }

    private func answer(_ choice: String) {
        live.respond(to: choice)
    }
}
