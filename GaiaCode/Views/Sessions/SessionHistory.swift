import GaiaSDK
import SwiftUI

struct SessionHistory: View {
    let item: CodeSession
    var body: some View {
        List {
            Section {
                Text(item.title).font(.headline)
                Text(item.repository + " · " + item.branch).font(.callout).foregroundStyle(.secondary)
            }
            if let turns = item.history, !turns.isEmpty {
                Section("Turns") {
                    ForEach(turns.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Turn \(index + 1)")
                                if let model = turns[index].model { Text(model) }
                            }
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            if let prompt = turns[index].prompt { Text(prompt).font(.headline) }
                            if let summary = turns[index].summary { Text(summary) }
                        }.padding(.vertical, 4).textSelection(.enabled)
                    }
                }
            } else {
                Text(item.message ?? "No completed turns yet.")
            }
        }
    }
}
