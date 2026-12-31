import GaiaSDK
import GaiaCodeReview
import SwiftUI

struct CodeSettingsToolbar: ToolbarContent {
    let catalog: CodeCapabilities?
    @Environment(\.codeSpeech) private var speech
    @State private var presented = false

    var body: some ToolbarContent {
        if let speech {
            // Expose the button directly to the native toolbar so it gets
            // the same control metrics as the adjacent sidebar toggle.
            ToolbarItem {
                Button("Settings", systemImage: "gearshape") { presented = true }
                    .accessibilityIdentifier("code.settings")
                    .help("Settings")
                    .keyboardShortcut(",")
                    .disabled(speech.call?.busy == true)
                    #if os(macOS)
                    .buttonStyle(.automatic)
                    .buttonBorderShape(.circle)
                    #endif
                    .sheet(isPresented: $presented) {
                        CodeSettingsView(model: speech, codeCatalog: catalog)
                    }
            }
        }
    }
}

struct CodeSettingsView: View {
    @Bindable var model: CodeSpeechSettings
    var codeCatalog: CodeCapabilities?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private var theme: some View {
        Picker("Theme", selection: $model.preferences.theme) {
            ForEach(CodeTheme.allCases, id: \.self) { mode in
                Text(mode.rawValue.capitalized).tag(mode)
            }
        }
    }

    private func detail(_ label: LocalizedStringKey, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(label).fixedSize()
                Spacer(minLength: 8)
                Text(verbatim: value).foregroundStyle(.secondary).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                Text(verbatim: value).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Connection") {
                    detail("Account", model.catalog?.account ?? "Paired account")
                        .accessibilityIdentifier("voice.account")
                    detail("Server", model.server)
                        .textSelection(.enabled)
                    if let codeCatalog, let api = model.workspace?.sessions {
                        CodeRepositoryButton(api: api, catalog: codeCatalog)
                    }
                    if let url = model.workspace?.sessions.githubSettingsURL {
                        Link(destination: url) {
                            Label("Manage GitHub connection", systemImage: "arrow.up.right.square")
                        }
                        .accessibilityIdentifier("code.settings.github")
                    }
                    if let expiration = model.workspace?.expiration {
                        detail("Access expires", expiration.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                Section("Appearance") {
                    if typeSize >= .xxLarge {
                        theme.pickerStyle(.menu)
                    } else {
                        theme.pickerStyle(.segmented)
                    }
                }
                if let catalog = model.catalog {
                    VoiceChoices(title: "Read aloud", key: "read", options: SpeechOptions(catalog.tts),
                                 selection: $model.preferences.read)
                    VoiceChoices(title: "Voice calls", key: "call", options: SpeechOptions(catalog.calls),
                                 selection: $model.preferences.call)
                }
                Section {
                    if let problem = model.status {
                        Text(problem).foregroundStyle(.secondary)
                    }
                    if model.loading {
                        ProgressView("Loading voices…")
                    } else {
                        Button("Refresh voices", systemImage: "arrow.clockwise") {
                            Task { await model.reload() }
                        }
                    }
                } footer: {
                    Text("Choices apply on this device. Read aloud sends a saved answer to your selected speech provider.")
                    if let choice = model.callingChoice,
                       let current = model.catalog?.calls.first(where: { $0.id == choice.id }) {
                        Text(current.textInput == true
                             ? "Calls support speech and typed messages."
                             : "Calls with this model require microphone input.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .privacySensitive()
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("voice.settings.done")
                }
            }
        }
        .preferredColorScheme(model.preferences.theme.scheme)
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 520, idealHeight: 650)
        #else
        // A compact form sheet on iPad can expose the provider alone and
        // obscure that its model and voice are also configurable.
        .presentationSizing(.page)
        #endif
    }
}

struct VoiceChoices: View {
    let title: String
    let key: String
    let options: SpeechOptions
    @Binding var selection: CodeSpeech.Choice?

    var body: some View {
        Section(title) {
            if let selected = selection, let current = options.model(for: selected) {
                let models = options.models(for: selected.provider)
                Picker("Provider", selection: Binding(get: { selected.provider }, set: { provider in
                    guard provider != selected.provider else { return }
                    selection = options.models(for: provider).first?.choice()
                })) {
                    ForEach(options.providers, id: \.self) { provider in
                        Text(verbatim: SpeechOptions.displayName(provider)).tag(provider)
                    }
                }
                .accessibilityIdentifier("voice.\(key).provider")
                .accessibilityLabel("\(title), provider")
                .accessibilityValue(Text(verbatim: SpeechOptions.displayName(selected.provider)))
                Picker("Model", selection: Binding(get: { selected.id }, set: { id in
                    guard id != selected.id else { return }
                    selection = models.first { $0.id == id }?.choice()
                })) {
                    ForEach(models) { row in
                        Text(verbatim: row.label).tag(row.id)
                    }
                }
                .accessibilityIdentifier("voice.\(key).model")
                .accessibilityLabel("\(title), model")
                .accessibilityValue(Text(verbatim: current.label))
                Picker("Voice", selection: Binding(get: { selected.voice }, set: {
                    selection = current.choice(voice: $0)
                })) {
                    ForEach(current.voices) { voice in
                        Text(verbatim: voice.label).tag(voice.id)
                    }
                }
                .accessibilityIdentifier("voice.\(key).voice")
                .accessibilityLabel("\(title), voice")
                .accessibilityValue(Text(verbatim: current.voices.first(where: { $0.id == selected.voice })?.label ?? selected.voice))
            } else if let selected = selection, !options.providers.isEmpty {
                Text("\(SpeechOptions.displayName(selected.provider)) is unavailable.")
                    .foregroundStyle(.secondary)
                Menu("Choose another provider") {
                    ForEach(options.providers, id: \.self) { provider in
                        Button(SpeechOptions.displayName(provider)) {
                            selection = options.models(for: provider).first?.choice()
                        }
                    }
                }
                .accessibilityIdentifier("voice.\(key).provider")
            } else {
                Text("No voices configured on this server.").foregroundStyle(.secondary)
            }
        }
    }
}
