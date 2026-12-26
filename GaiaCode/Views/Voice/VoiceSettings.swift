import GaiaSDK
import SwiftUI

struct CodeSettingsButton: View {
    @Environment(\.codeSpeech) private var speech
    @State private var presented = false

    var body: some View {
        if let speech {
            Button("Settings", systemImage: "gearshape") { presented = true }
                .accessibilityIdentifier("code.settings")
                .keyboardShortcut(",")
                .disabled(speech.call?.busy == true)
                .sheet(isPresented: $presented) {
                    CodeSettingsView(model: speech)
                }
        }
    }
}

struct CodeSettingsView: View {
    @Bindable var model: CodeSpeechSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Connection") {
                    LabeledContent("Account", value: model.catalog?.account ?? "Paired account")
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("voice.account")
                    LabeledContent("Server", value: model.server)
                        .textSelection(.enabled)
                    if let expiration = model.workspace?.expiration {
                        LabeledContent("Current access", value: expiration.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                Section("Appearance") {
                    Picker("Theme", selection: $model.preferences.theme) {
                        ForEach(CodeTheme.allCases, id: \.self) { mode in
                            Text(mode.rawValue.capitalized).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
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
                    Button("Done") { dismiss() }.accessibilityIdentifier("voice.settings.done")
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
                Picker("Model", selection: Binding(get: { selected.id }, set: { id in
                    guard id != selected.id else { return }
                    selection = models.first { $0.id == id }?.choice()
                })) {
                    ForEach(models) { row in
                        Text(verbatim: row.label).tag(row.id)
                    }
                }
                .accessibilityIdentifier("voice.\(key).model")
                Picker("Voice", selection: Binding(get: { selected.voice }, set: {
                    selection = current.choice(voice: $0)
                })) {
                    ForEach(current.voices) { voice in
                        Text(verbatim: voice.label).tag(voice.id)
                    }
                }
                .accessibilityIdentifier("voice.\(key).voice")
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
