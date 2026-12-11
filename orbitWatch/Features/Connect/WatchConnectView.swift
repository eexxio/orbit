import SwiftUI

/// First run on the watch: the server address is synced from the iPhone, because typing a password
/// on a 46 mm screen is a punishment. The fields stay for the case where the phone is away.
///
/// Each field carries its own label above it: a placeholder alone is nearly invisible in a watchOS
/// list row, and an unlabelled row reads as an empty card.
struct WatchConnectView: View {
    private let client = HermesClient.shared

    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        List {
            Section {
                field("Server", text: $address, placeholder: "hermes.example.com")
                field("Username", text: $username, placeholder: "you")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Password").font(.system(size: 10)).foregroundStyle(.secondary)
                    SecureField("password", text: $password).font(.system(size: 12))
                }
            } header: {
                Text("Your Hermes server")
            }

            Section {
                Button {
                    save()
                } label: {
                    Label("Connect", systemImage: "link")
                }
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                Button {
                    WatchLink.shared.requestSetup()
                } label: {
                    Label("Sync from iPhone", systemImage: "iphone.and.arrow.forward")
                }
            } footer: {
                if let error {
                    Text(error).font(.system(size: 11)).foregroundStyle(.orange)
                } else {
                    Text("Type it once on the phone in orbit → Settings and it lands here.")
                        .font(.system(size: 11))
                }
            }
        }
        .onAppear(perform: fill)
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            TextField(placeholder, text: text).font(.system(size: 12))
        }
    }

    private func fill() {
        address = client.address
        username = client.username
        password = client.password
    }

    private func save() {
        client.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        client.username = username
        client.password = password
        Task {
            let failure = await client.connect()
            error = failure?.localizedDescription
        }
    }
}
