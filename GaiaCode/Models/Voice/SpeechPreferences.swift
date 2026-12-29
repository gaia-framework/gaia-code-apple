import CryptoKit
import GaiaSDK
import SwiftUI

enum CodeTheme: String, Codable, CaseIterable {
    case system, light, dark
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct SpeechPreferences: Codable, Equatable {
    var theme = CodeTheme.system
    var read: CodeSpeech.Choice?
    var call: CodeSpeech.Choice?

    mutating func reconcile(_ catalog: CodeSpeech.Catalog) {
        read = SpeechOptions(catalog.tts).resolved(read)
        call = SpeechOptions(catalog.calls).resolved(call)
    }

    static func key(server: String, scope: String?) -> String? {
        guard let scope, !scope.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data((server + "\n" + scope).utf8))
        return "code.speech." + Data(digest).base64EncodedString()
    }
}
