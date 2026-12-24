import SwiftUI

/// An update follows the tail only if the reader is already there. A single
/// end marker works for both lazy chat rows and rolling terminal buffers.
struct ReadingTimeline<Revision: Equatable, Content: View>: View {
    let revision: Revision
    @ViewBuilder let content: () -> Content
    @State private var followsLatest = true
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { reader in
            GeometryReader { viewport in
                ScrollView {
                    content()
                    Color.clear.frame(height: 1)
                        .id(space)
                        .background {
                            GeometryReader { end in
                                Color.clear.preference(
                                    key: TimelineEnd.self,
                                    value: end.frame(in: .named(space)).maxY)
                            }
                        }
                }
                .coordinateSpace(name: space)
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.interactively)
                .onPreferenceChange(TimelineEnd.self) { edge in
                    followsLatest = edge <= viewport.size.height + 32
                }
                .onChange(of: revision) {
                    if followsLatest { reader.scrollTo(space, anchor: .bottom) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !followsLatest {
                        Button("Latest", systemImage: "arrow.down") {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                reader.scrollTo(space, anchor: .bottom)
                            }
                        }
                        .accessibilityLabel("Go to latest")
                        .buttonStyle(.borderedProminent)
                        .padding(8)
                    }
                }
            }
        }
    }
}

private struct TimelineEnd: PreferenceKey {
    static let defaultValue: CGFloat = .zero
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
