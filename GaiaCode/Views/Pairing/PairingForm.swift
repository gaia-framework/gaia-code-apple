import GaiaSDK
import SwiftUI

struct PairingForm: View {
    let paired: (CodeWorkspaceClient) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var code = ""
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("GAIA server") {
                    TextField("https://gaia.example.com/api/v1", text: $address)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        #endif
                    SecureField("Pairing code", text: $code)
                        .privacySensitive()
                    Text("In Assistant, open More → Code preview → Pair GAIA Code. Enter the one-time code only for the server that issued it.")
                        .foregroundStyle(.secondary).font(.callout)
                }
                if let failure { Text(failure) }
                if busy { ProgressView("Pairing…") }
                else {
                    Button("Connect") { Task { await connect() } }
                        .buttonStyle(.borderedProminent).disabled(address.isEmpty || code.isEmpty)
                }
            }
            .disabled(busy)
            .formStyle(.grouped)
            .navigationTitle("Pair with GAIA")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            #if os(macOS)
            .frame(width: 490, height: 350)
            #endif
        }
    }

    private func connect() async {
        guard !busy else { return }
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let endpoint = try? CodeWorkspaceClient.checkedEndpoint(url) else {
            failure = "Enter an HTTPS API address ending in /api/v1. Localhost may use HTTP."
            return
        }
        busy = true
        failure = nil
        defer { busy = false; code = "" }
        do {
            paired(try await CodeWorkspaceClient.pair(endpoint: endpoint, code: code.trimmingCharacters(in: .whitespacesAndNewlines)))
        } catch {
            failure = "Pairing failed. Verify the server and request a fresh code."
        }
    }
}
