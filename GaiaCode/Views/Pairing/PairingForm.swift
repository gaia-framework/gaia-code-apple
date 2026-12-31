import GaiaSDK
import SwiftUI

struct PairingForm: View {
    let paired: (CodeWorkspaceClient) -> Void
    private let exampleAddress: String
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var code = ""
    @State private var busy = false
    @State private var failure: Field?

    init(address: String = "", exampleHost: String = "gaia.example.com", paired: @escaping (CodeWorkspaceClient) -> Void) {
        _address = State(initialValue: address)
        exampleAddress = "https://\(exampleHost)/api/v1"
        self.paired = paired
    }

    private enum Field { case server, code }

    private func entry(_ binding: Binding<String>) -> Binding<String> {
        Binding(get: { binding.wrappedValue }, set: { updated in
            guard updated != binding.wrappedValue else { return }
            failure = nil
            binding.wrappedValue = updated
        })
    }

    @ViewBuilder private func warning(_ field: Field) -> some View {
        if failure == field {
            let message = field == .server
                ? "Enter an HTTPS API address ending in /api/v1. Localhost may use HTTP."
                : "Pairing failed. Verify the server and request a fresh code."
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).accessibilityHidden(true)
                Text(message)
                    .accessibilityIdentifier(field == .server ? "pairing.invalidAddress" : "pairing.failed")
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .font(.callout)
            .accessibilityElement(children: .contain)
            .onAppear { AccessibilityNotification.Announcement(message).post() }
        }
    }
    @FocusState private var focus: Field?

    private var ready: Bool {
        !busy && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Server", text: entry($address), prompt: Text(verbatim: exampleAddress))
                        .accessibilityLabel("GAIA server address")
                        .autocorrectionDisabled()
                        .focused($focus, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { focus = .code }
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                    warning(.server)
                    SecureField("Pairing code", text: entry($code))
                        .focused($focus, equals: .code)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .submitLabel(.go)
                        .onSubmit { if ready { Task { await connect() } } }
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    warning(.code)
                } header: {
                    Text("API address and one-time code")
                } footer: {
                    Text("In GAIA Assistant, open More → Code. On the web, open Code → Devices. Choose Pair GAIA Code and enter the API address and one-time code shown together. Pairing closes offline reviews and clears unsaved notes.")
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
            .onAppear { focus = address.isEmpty ? .server : .code }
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

    static func submit(address: String, exchange: (URL) async -> Void) async -> Bool {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let endpoint = try? CodeWorkspaceClient.checkedEndpoint(url) else { return false }
        await exchange(endpoint)
        return true
    }

    private func connect() async {
        guard ready else { return }
        guard await Self.submit(address: address, exchange: exchange) else {
            focus = .server
            failure = .server
            return
        }
    }

    private func exchange(_ endpoint: URL) async {
        busy = true
        failure = nil
        defer { busy = false; code = "" }
        do {
            paired(try await CodeWorkspaceClient.pair(endpoint: endpoint, code: code.trimmingCharacters(in: .whitespacesAndNewlines)))
        } catch {
            focus = .code
            failure = .code
        }
    }
}
