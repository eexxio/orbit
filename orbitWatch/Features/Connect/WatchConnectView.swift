import SwiftUI

/// First run on the watch: the server address is synced from the iPhone, because typing a password
/// on a 46 mm screen is a punishment. The fields stay for the case where the phone is away.
struct WatchConnectView: View {
    private let client = HermesClient.shared

    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        List {
            Section {
                TextField("Server", text: $address)
                    .font(.system(size: 12))
                TextField("Username", text: $username)
                    .font(.system(size: 12))
                SecureField("Password", text: $password)
                    .font(.system(size: 12))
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
                    Text("Type it on the phone in orbit → Settings; it lands here on its own.")
                        .font(.system(size: 11))
                }
            }
        }
        .onAppear(perform: fill)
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
