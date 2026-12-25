import GaiaSDK
import SwiftUI

struct PairingForm: View {
    let paired: (CodeWorkspaceClient) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var code = ""
    @State private var busy = false
    @State private var failure: String?

    private enum Field { case server, code }
    @FocusState private var focus: Field?

    private var ready: Bool {
        !busy && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://gaia.example.com/api/v1", text: $address)
                        .accessibilityLabel("GAIA server address")
                        .autocorrectionDisabled()
                        .focused($focus, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { focus = .code }
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Pairing code", text: $code)
                        .focused($focus, equals: .code)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .submitLabel(.go)
                        .onSubmit { if ready { Task { await connect() } } }
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                } header: {
                    Text("API address and one-time code")
                } footer: {
                    Text("In Assistant, open Code and choose Pair GAIA Code. Enter the API address and code shown together. Pairing closes offline reviews and clears unsaved notes.")
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
            .disabled(busy)
            .scrollDismissesKeyboard(.interactively)
            .formStyle(.grouped)
            .navigationTitle("Pair with GAIA")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            #if os(macOS)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                    connectButton.keyboardShortcut(.defaultAction)
                }
                .padding()
            }
            #else
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    connectButton.keyboardShortcut(.return, modifiers: .command)
                }
            }
            #endif
            .interactiveDismissDisabled(busy)
            .onAppear { focus = .server }
            #if os(macOS)
            .frame(minWidth: 460, idealWidth: 500, minHeight: 300, idealHeight: 400)
            #endif
        }
    }

    private var connectButton: some View {
        Button { Task { await connect() } } label: {
            if busy { ProgressView("Connecting…").controlSize(.small) } else { Text("Connect") }
        }
        .disabled(!ready)
    }

    private func connect() async {
        guard ready else { return }
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let endpoint = try? CodeWorkspaceClient.checkedEndpoint(url) else {
            focus = .server
            failure = "Enter an HTTPS API address ending in /api/v1. Localhost may use HTTP."
            return
        }
        busy = true
        failure = nil
        defer { busy = false; code = "" }
        do {
            paired(try await CodeWorkspaceClient.pair(endpoint: endpoint, code: code.trimmingCharacters(in: .whitespacesAndNewlines)))
        } catch {
            focus = .code
            failure = "Pairing failed. Verify the server and request a fresh code."
        }
    }
}
