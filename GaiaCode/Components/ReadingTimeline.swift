import GaiaCodeReview
import SwiftUI

/// An update follows the tail only if the reader is already there. A single
/// end marker works for both lazy chat rows and rolling terminal buffers.
struct ReadingTimeline<Revision: Equatable, Content: View>: View {
    let revision: Revision
    var keepPositionOnResize = false
    var jump: ConversationWindow.Jump?
    var loadEdge: ((ConversationWindow.Direction) -> Void)?
    var jumpToFirst: (() -> Void)?
    var returnToLatest: (() -> Void)?
    @ViewBuilder let content: () -> Content
    @State private var followsLatest = true
    @State private var pendingAnchor: Namespace.ID?
    @Namespace private var beginning
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Update: Equatable {
        let revision: Revision
        let jump: ConversationWindow.Jump?
    }

    var body: some View {
        ScrollViewReader { reader in
            GeometryReader { viewport in
                #if os(macOS)
                let threshold = viewport.size.height + 32
                let coordinateSpace = space
                #endif
                ScrollView {
                    Color.clear.frame(height: 0).id(beginning)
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
                .modifier(TimelinePaging(load: loadEdge, followsLatest: $followsLatest))
                .onChange(of: Update(revision: revision, jump: jump), initial: true) { previous, current in
                    // Paging onto the live tail changes both values. Preserve the last
                    // visible turn instead of skipping the newly loaded replies.
                    if previous.jump == current.jump && previous.revision != current.revision {
                        if followsLatest && returnToLatest == nil { reader.scrollTo(space, anchor: .bottom) }
                        return
                    }
                    // The initial callback restores the session's anchor after changing tabs.
                    guard let jump = current.jump else { return }
                    if jump.turn == 0 && jump.alignTop {
                        reader.scrollTo(beginning, anchor: .top)
                    } else if let turn = jump.turn {
                        reader.scrollTo(turn, anchor: jump.alignTop ? .top : .bottom)
                    } else {
                        reader.scrollTo(space, anchor: .bottom)
                    }
                }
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
                .overlay(alignment: .bottomTrailing) {
                    if !followsLatest || returnToLatest != nil {
                        HStack(spacing: 8) {
                            if let jumpToFirst {
                                Button("First message", systemImage: "arrow.up.to.line", action: jumpToFirst)
                                    .accessibilityIdentifier("history.first")
                                    .help("First message")
                                    .buttonStyle(.bordered)
                            }
                            Button("Latest", systemImage: "arrow.down") {
                                if let returnToLatest { returnToLatest(); return }
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                    reader.scrollTo(space, anchor: .bottom)
                                }
                            }
                            .accessibilityLabel("Go to latest")
                            .help("Go to latest")
                            .buttonStyle(.borderedProminent)
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                        #if os(iOS)
                        .controlSize(.large)
                        #endif
                        .padding(8)
                    }
                }
            }
        }
    }
}

/// Only page after a user scroll. Keyboard layout, disclosure expansion and
/// programmatic anchor restoration must never request another page.
private struct TimelinePaging: ViewModifier {
    let load: ((ConversationWindow.Direction) -> Void)?
    @Binding var followsLatest: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15, *), let load {
            content.onScrollPhaseChange { previous, current, context in
                guard current == .idle, previous == .interacting || previous == .decelerating else { return }
                let geometry = context.geometry
                // On hardware the keyboard can change the viewport in the same
                // frame as a drag. Use the settled position for the jump controls.
                followsLatest = geometry.contentSize.height <= geometry.visibleRect.maxY + 32
                guard geometry.contentSize.height > geometry.containerSize.height + 32 else { return }
                if geometry.visibleRect.minY <= 24 {
                    load(.older)
                } else if geometry.visibleRect.maxY >= geometry.contentSize.height - 24 {
                    load(.newer)
                }
            }
        } else {
            content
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
