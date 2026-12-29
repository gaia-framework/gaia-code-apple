import GaiaSDK
import SwiftUI

/// The view zooms locally. Only explicit Fit to pane requests resize a guest.
struct BrowserSurface: View {
    let page: CodeBrowserSession
    let model: SharedBrowserModel

    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag = CGSize.zero

    private var zoom: CGFloat { min(4, max(1, model.zoom * pinch)) }

    private func projection(size: CGSize, drag: CGSize) -> BrowserFrame {
        let pan = CGSize(width: model.pan.width + drag.width, height: model.pan.height + drag.height)
        return BrowserFrame(viewport: page.viewport, size: size, zoom: zoom, pan: pan)
    }

    var body: some View {
        GeometryReader { proxy in
            let frame = projection(size: proxy.size, drag: drag)
            ZStack {
                Color.primary.opacity(0.045)
                if let image = model.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: frame.bounds.width, height: frame.bounds.height)
                        .offset(x: frame.bounds.midX - proxy.size.width / 2,
                                y: frame.bounds.midY - proxy.size.height / 2)
                        .opacity(model.stale ? 0.4 : 1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(page.kind == "computer" ? "Desktop view" : "Browser view")
                        .accessibilityValue(page.address)
                        .accessibilityIdentifier("sharedBrowser.frame")
                        .accessibilityHint(hint)
                } else {
                    ContentUnavailableView("Waiting for a view", systemImage: "rectangle.dashed")
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            #if os(macOS)
            .background {
                BrowserWheel { location, translation in
                    scroll(frame, at: location, translation: translation)
                }
            }
            #endif
            .gesture(SpatialTapGesture().onEnded { tap in
                guard model.image != nil, model.permits("click"),
                      let point = frame.point(tap.location) else { return }
                model.perform(.click(x: point.x, y: point.y))
            })
            .simultaneousGesture(DragGesture(minimumDistance: 8)
                .updating($drag) { value, state, _ in
                    if zoom > 1 { state = value.translation }
                }
                .onEnded { value in
                    if zoom > 1 {
                        let panned = projection(size: proxy.size, drag: value.translation)
                        model.pan(to: panned, size: proxy.size)
                    } else {
                        scroll(frame, at: value.startLocation, translation: value.translation)
                    }
                })
            .simultaneousGesture(MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in model.setZoom(model.zoom * value.magnification) })
            .overlay(alignment: .topTrailing) {
                if model.zoom > 1 {
                    Button { model.resetZoom() } label: {
                        Label("Reset zoom", systemImage: "minus.magnifyingglass")
                            .font(.callout)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sharedBrowser.resetZoom")
                    .padding(8)
                }
            }
        }
    }

    private var hint: String {
        if !page.human { return "Take over to interact." }
        if zoom > 1 { return "Drag to pan. Reset zoom to scroll." }
        return "Tap to click, drag to scroll or pinch to zoom."
    }

    private func scroll(_ frame: BrowserFrame, at location: CGPoint, translation: CGSize) {
        guard model.image != nil, model.permits("scroll"),
              let input = frame.scroll(at: location, translation: translation) else { return }
        model.perform(.input(input))
    }
}

struct BrowserInputBar: View {
    let page: CodeBrowserSession
    @Bindable var model: SharedBrowserModel
    let typing: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            if page.allows("text") {
                TextField(page.kind == "computer" ? "Type on desktop" : "Type into page", text: $model.input)
                    .textFieldStyle(.roundedBorder)
                    .focused(typing)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.send)
                    #endif
                    .disabled(model.stale)
                    .accessibilityIdentifier("sharedBrowser.text")
                    .onSubmit { if canSend { send() } }
                #if os(iOS)
                if typing.wrappedValue {
                    Button { typing.wrappedValue = false } label: {
                        Label("Dismiss keyboard", systemImage: "keyboard.chevron.compact.down")
                            .labelStyle(.iconOnly)
                            .browserControlTarget()
                    }
                    .accessibilityIdentifier("sharedBrowser.dismissKeyboard")
                }
                #endif
                Button(action: send) {
                    Label("Send text", systemImage: "arrow.up.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .browserControlTarget()
                }
                .disabled(!canSend)
                .help("Send text to the selected field")
                .accessibilityIdentifier("sharedBrowser.send")
            }
            if page.allows("key") || page.allows("scroll") {
                Menu {
                    if page.allows("key") {
                        ForEach(["Enter", "Tab", "Shift+Tab", "Escape", "Space", "Backspace", "Delete",
                                 "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown"],
                                id: \.self) { key in
                            Button(key) { model.perform(.input(.key(key))) }
                        }
                    }
                    if page.allows("scroll") {
                        Divider()
                        Button("Scroll up") { scroll(-1) }
                        Button("Scroll down") { scroll(1) }
                    }
                } label: {
                    Label(page.kind == "computer" ? "Desktop controls" : "Page controls", systemImage: "keyboard")
                        .labelStyle(.iconOnly)
                        .browserControlTarget()
                }
                .disabled(model.busy || model.stale)
                .accessibilityIdentifier("sharedBrowser.keyboard")
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 10)
        if page.allows("text"), !model.input.isEmpty && !validInput {
            Text("Send one line at a time, up to 1,024 characters.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
        }
    }

    private var validInput: Bool {
        model.input.utf16.count <= 1024 && CodeBrowserInput.textChunks(model.input)?.count == 1
    }

    private var canSend: Bool {
        model.permits("text") && validInput
    }

    private func send() { model.perform(.input(.text(model.input))) }

    private func scroll(_ direction: Int) {
        model.perform(.input(.scroll(x: page.width / 2, y: page.height / 2, deltaX: 0,
                                     deltaY: direction * min(1200, page.height * 2 / 3))))
    }
}
