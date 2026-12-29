import GaiaSDK

/// Selectable voice models from one capability (read-aloud or live calls).
/// Provider is part of every model key. Two services may use the same model ID.
struct SpeechOptions {
    private let available: [CodeSpeech.Model]
    let providers: [String]

    init(_ catalog: [CodeSpeech.Model]) {
        available = catalog.filter { !$0.voices.isEmpty }
        var seen = Set<String>()
        providers = available.compactMap { seen.insert($0.provider).inserted ? $0.provider : nil }
    }

    func models(for provider: String) -> [CodeSpeech.Model] {
        available.filter { $0.provider == provider }
    }

    func model(for choice: CodeSpeech.Choice) -> CodeSpeech.Model? {
        available.first { $0.id == choice.id }
    }

    func resolved(_ choice: CodeSpeech.Choice?) -> CodeSpeech.Choice? {
        if let choice {
            if let model = model(for: choice) { return model.choice(voice: choice.voice) }
            // Keep the user's selection if that provider goes offline. Never
            // route a call or a saved answer to another provider implicitly.
            return available.first(where: { $0.provider == choice.provider })?.choice() ?? choice
        }
        return available.first?.choice()
    }

    static func displayName(_ provider: String) -> String {
        switch provider.lowercased() {
        case "openai": "OpenAI"
        case "azure": "Azure"
        case "google": "Google"
        case "vertex": "Vertex AI"
        case "xai": "xAI"
        case "meta": "Meta"
        case "elevenlabs": "ElevenLabs"
        default: provider
        }
    }
}
