import GaiaSDK
import SwiftUI

struct PairingForm: View {
    let paired: (CodeWorkspaceClient) -> Void
    private let trust = TrustedPairing.shared
    @State private var policy: CodeDevicePolicy?
    @State private var remember = false
    @State private var deviceLabel = ""
    @State private var fallback: CodeWorkspaceClient?
    @State private var failedEnrollment = false

    private var platform: (name: String, code: String) {
        #if os(macOS)
        ("Mac", "macos")
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? ("iPad", "ipados") : ("iPhone", "ios")
        #endif
    }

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

    private func readPolicy() async {
        policy = nil
        remember = false
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trust.canEnroll, let url = URL(string: text), let endpoint = try? CodeWorkspaceClient.checkedEndpoint(url)
        else { return }
        do {
            try await Task.sleep(for: .milliseconds(300))
            let available = try await CodeWorkspaceClient.devicePolicy(endpoint: endpoint)
            guard !Task.isCancelled, available.enabled, available.idleDays > 0 else { return }
            policy = available
        } catch { return }
    }

    @ViewBuilder private var persistence: some View {
        if let policy, trust.canEnroll {
            Section {
                Toggle("Stay signed in on this \(platform.name)", isOn: $remember)
                    .accessibilityIdentifier("pairing.remember")
                if remember {
                    TextField("Device name", text: $deviceLabel, prompt: Text(platform.name))
                        .accessibilityIdentifier("pairing.label")
                        .onChange(of: deviceLabel) { deviceLabel = String(deviceLabel.prefix(60)) }
                }
            } footer: {
                Text("Only use this on a device you trust. Approve it in GAIA Assistant. Access expires after \(policy.idleDays) days of inactivity.")
                if policy.allowUntilRemoved {
                    Text("You can also choose until removed when approving a supported device.")
                }
            }
        }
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
                persistence
            }
            .task(id: address) { await readPolicy() }
            .alert("Couldn’t save this device", isPresented: $failedEnrollment) {
                Button(fallback == nil ? "Use a new temporary code" : "Continue temporarily") {
                    if let fallback { paired(fallback) }
                    else { remember = false; focus = .code }
                    fallback = nil
                }
                Button("Cancel", role: .cancel) {
                    let old = fallback
                    fallback = nil
                    Task { try? await old?.logout() }
                }
            } message: {
                Text(fallback == nil
                     ? "Get a fresh pairing code in Assistant. Keep Stay signed in off for a temporary connection."
                     : "Check Keychain access and your server policy. A temporary connection ends when you close the window or access expires.")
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
            .frame(minWidth: 460, idealWidth: 500, minHeight: 380, idealHeight: 510)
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
            let temporary = try await CodeWorkspaceClient.pair(
                endpoint: endpoint, code: code.trimmingCharacters(in: .whitespacesAndNewlines))
            guard remember, policy?.enabled == true else { paired(temporary); return }
            let label = deviceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                try await trust.enroll(temporary, label: label.isEmpty ? platform.name : label, platform: platform.code)
                dismiss()
            } catch TrustedPairing.EnrollmentFailure.needsNewCode {
                fallback = nil
                failedEnrollment = true
            } catch {
                fallback = temporary
                failedEnrollment = true
            }
        } catch {
            focus = .code
            failure = .code
        }
    }
}
