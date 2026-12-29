import SwiftUI

/// Give the current choice room to wrap, including at accessibility text sizes.
struct SelectionMenu<Options: View>: View {
    let title: LocalizedStringKey
    let value: String
    @Binding var selection: String
    @ViewBuilder let options: () -> Options

    var body: some View {
        Menu {
            Picker(title, selection: $selection, content: options)
                .pickerStyle(.inline)
        } label: {
            HStack(spacing: 10) {
                Text(verbatim: value)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.footnote)
            }
            .contentShape(Rectangle())
        }
        #if os(iOS)
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 12))
        .controlSize(.large)
        #else
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        #endif
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: value))
    }
}
