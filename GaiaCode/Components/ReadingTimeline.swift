import GaiaCodeReview
import SwiftUI

/// An update follows the tail only if the reader is already there. A single
/// end marker works for both lazy chat rows and rolling terminal buffers.
struct ReadingTimeline<Revision: Equatable, Content: View>: View {
    let revision: Revision
    var keepPositionOnResize = false
    @ViewBuilder let content: () -> Content
    @State private var followsLatest = true
    @State private var pendingAnchor: Namespace.ID?
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { reader in
            GeometryReader { viewport in
                #if os(macOS)
                let threshold = viewport.size.height + 32
                let coordinateSpace = space
                #endif
                ScrollView {
                    if #available(macOS 15, *) {
                        content()
                    } else {
                        // macOS 14 has a single anchor for both alignment and initial position.
                        content().frame(minHeight: max(0, viewport.size.height - 1), alignment: .top)
                    }
                    Color.clear.frame(height: 1)
                        .id(space)
                        #if os(macOS)
                        .onGeometryChange(for: Bool.self) { end in
                            end.frame(in: .named(coordinateSpace)).maxY <= threshold
                        } action: { nearEnd in
                            followsLatest = nearEnd
                        }
                        #endif
                }
                .coordinateSpace(name: space)
                .environment(\.pendingCodeActivityAnchor, $pendingAnchor)
                .onChange(of: pendingAnchor) {
                    guard let anchor = pendingAnchor else { return }
                    pendingAnchor = nil
                    // Let the disclosure and the first lines of a late-arriving diff stay together.
                    reader.scrollTo(anchor, anchor: UnitPoint(x: 0.5, y: 0.28))
                }
                .timelineAnchors(keepPositionOnResize: keepPositionOnResize)
                .scrollDismissesKeyboard(.interactively)
                #if os(iOS)
                // Measure the keyboard resize and distance to the end together.
                // Separate callbacks can mistake a shorter viewport for a swipe.
                .onScrollGeometryChange(for: TimelineViewport.self) { geometry in
                    TimelineViewport(height: geometry.containerSize.height,
                                     nearEnd: geometry.contentSize.height <= geometry.visibleRect.maxY + 32)
                } action: { previous, current in
                    guard current.height > 0 else { return }
                    // A keyboard animation may shrink the viewport by just a few
                    // points per frame. Apply the tolerance only to distance from
                    // the tail, and leave expanded disclosures at their own anchor.
                    if followsLatest && !current.nearEnd && pendingAnchor == nil
                        && current.height < previous.height {
                        reader.scrollTo(space, anchor: .bottom)
                    } else {
                        followsLatest = current.nearEnd
                    }
                }
                #endif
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
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Go to latest")
                        .help("Go to latest")
                        .buttonStyle(.borderedProminent)
                        .padding(8)
                    }
                }
            }
        }
    }
}

private extension View {
    // Open at the newest output, but don't push a short thread down to the composer.
    @ViewBuilder func timelineAnchors(keepPositionOnResize: Bool) -> some View {
        if #available(macOS 15, *) {
            defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.top, for: .alignment)
                .defaultScrollAnchor(keepPositionOnResize ? .top : .bottom, for: .sizeChanges)
        } else {
            defaultScrollAnchor(.bottom)
        }
    }
}

#if os(iOS)
private struct TimelineViewport: Equatable {
    let height: CGFloat
    let nearEnd: Bool
}
#endif
