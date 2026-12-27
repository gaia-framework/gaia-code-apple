import GaiaCodeReview
import SwiftUI

struct TimelineUpdate<Revision: Equatable>: Equatable {
    let revision: Revision
    let jump: ConversationWindow.Jump?
    let atLatestPage: Bool

    func shouldFollow(from previous: Self) -> Bool {
        // A page change owns its scroll anchor. While loading a newer page,
        // reaching the bottom of an older one doesn't mean we're at the live tail.
        previous.jump == jump && previous.revision != revision && (previous.atLatestPage || atLatestPage)
    }
}

/// An update follows the tail only if the reader is already there. A single
/// end marker works for both lazy chat rows and rolling terminal buffers.
struct ReadingTimeline<Revision: Equatable, Content: View>: View {
    let revision: Revision
    var keepPositionOnResize = false
    var showsEndShortcut = false
    var jump: ConversationWindow.Jump?
    var atLatestPage = true
    var loadEdge: ((ConversationWindow.Direction) -> Void)?
    var resumeLatest: (() -> Void)?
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
                    #if os(macOS)
                    // Mouse-wheel scrolling can reach an edge without a gesture
                    // phase change. Watch both sentinels, including on macOS 14.
                    Color.clear.frame(height: 0)
                        .onGeometryChange(for: Bool.self) { start in
                            start.frame(in: .named(coordinateSpace)).minY >= -24
                        } action: { nearStart in
                            if nearStart { loadEdge?(.older) }
                        }
                    #endif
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
                            if nearEnd && !atLatestPage { loadEdge?(.newer) }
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
                #if os(iOS)
                .modifier(TimelinePaging(load: loadEdge, followsLatest: $followsLatest))
                #endif
                .task(id: jump?.id) {
                    guard let jump else { return }
                    // The lazy stack needs the new absolute indices before a
                    // retained first/last row can become the scroll target.
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    if let turn = jump.turn {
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
                .onChange(of: TimelineUpdate(revision: revision, jump: jump, atLatestPage: atLatestPage)) { previous, current in
                    guard followsLatest, current.shouldFollow(from: previous) else { return }
                    if atLatestPage {
                        reader.scrollTo(space, anchor: .bottom)
                    } else {
                        // A new turn can outgrow a completely full retained
                        // window while the reader is pinned to its final row.
                        resumeLatest?()
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if showsEndShortcut && !followsLatest {
                        Button("Latest", systemImage: "arrow.down") {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                reader.scrollTo(space, anchor: .bottom)
                            }
                        }
                        .accessibilityLabel("Go to latest")
                        .help("Go to latest")
                        .buttonStyle(.borderedProminent)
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

#if os(iOS)
/// Only page after a user scroll. Keyboard layout, disclosure expansion and
/// programmatic anchor restoration must never request another page.
private struct TimelinePaging: ViewModifier {
    let load: ((ConversationWindow.Direction) -> Void)?
    @Binding var followsLatest: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if let load {
            content.onScrollPhaseChange { previous, current, context in
                guard current == .idle, previous == .interacting || previous == .decelerating else { return }
                let geometry = context.geometry
                // On hardware the keyboard can change the viewport in the same
                // frame as a drag. Use the settled position when following live output.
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

#endif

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
