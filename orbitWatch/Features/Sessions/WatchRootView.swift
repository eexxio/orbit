import SwiftUI
import Foundation

/// Where the watch starts: the recent chats, or the setup screen while the server is still unknown.
struct WatchRootView: View {
    private let client = HermesClient.shared
    @State private var path: [WatchRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if client.isConfigured { sessionList } else { WatchConnectView() }
            }
            .navigationTitle("orbit")
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .chat(let key): WatchChatView(key: key)
                }
            }
        }
        .task { await connectIfNeeded() }
    }

    private var sessionList: some View {
        List {
            Section {
                ForEach(client.sessions) { session in
                    NavigationLink(value: WatchRoute.chat(session.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.title).font(.footnote).lineLimit(2)
                            if let when = Self.relative(session.lastActive) {
                                Text(when).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                NavigationLink(value: WatchRoute.chat(nil)) {
                    Label("New chat", systemImage: "plus.bubble")
                }
            } header: {
                statusLine
            }
        }
    }

    /// One line about the connection: quiet when it works, a retry when it doesn't.
    @ViewBuilder private var statusLine: some View {
        switch client.state {
        case .failed(let message):
            Button {
                Task { await client.connect() }
            } label: {
                Label(message, systemImage: "arrow.clockwise").font(.system(size: 11)).lineLimit(2)
            }
        case .connecting:
            Label("Connecting…", systemImage: "ellipsis").font(.system(size: 11))
        default:
            Text(client.serverVersion != nil ? "Ready" : "orbit")
        }
    }

    private func connectIfNeeded() async {
        guard client.isConfigured else { return }
        if case .connected = client.state { return }
        if case .connecting = client.state { return }
        await client.connect()
        #if DEBUG
        // The screenshots job opens one screen directly; there is no touch automation on watchOS
        // that is worth wiring up for four stills.
        switch ProcessInfo.processInfo.environment["ORBIT_UI_PREVIEW"] {
        case "chat" where client.sessions.count > 2: path = [.chat(client.sessions[2].id)]
        case "approval" where !client.sessions.isEmpty: path = [.chat(client.sessions[0].id)]
        default: break
        }
        #endif
    }

    private static func relative(_ stamp: TimeInterval?) -> String? {
        guard let stamp else { return nil }
        let date = Date(timeIntervalSince1970: stamp)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}

/// A destination in the watch app's stack. A chat is either an existing session key or a new one.
enum WatchRoute: Hashable {
    case chat(String?)
}
