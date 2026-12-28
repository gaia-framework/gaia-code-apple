#if DEBUG
import SwiftUI

/// Offline conversation fixture. No server, account or workspace required.
struct ConversationPreview: View {
    var body: some View {
        NavigationStack {
            let count = CommandLine.arguments.contains("--short-thread") ? 1 : 18
            ReadingTimeline(revision: count) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(1...count, id: \.self) { index in
                        DiscussionExchange(
                            question: "What changed in step \(index)?",
                            answer: """
                                The **Clock** component now reads the local date.

                                ~~~swift
                                let day = calendar.startOfDay(for: selectedDate.addingTimeInterval(60))
                                ~~~

                                Both checks passed.
                                """
                        )
                    }
                }
                .frame(maxWidth: 780)
                .padding()
            }
            .navigationTitle("Discussion")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
    }
}
#endif
