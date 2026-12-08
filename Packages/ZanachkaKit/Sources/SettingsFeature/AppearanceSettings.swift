import DesignSystem
import SwiftUI
#if canImport(WidgetKit)
    import WidgetKit
#endif

extension Palette {
    var name: String {
        String(localized: String.LocalizationValue("appearance." + rawValue), bundle: .module)
    }
}

/// Light and dark looks are chosen apart; the system picks which one shows.
struct AppearanceSettings: View {
    @AppStorage(Appearance.lightKey, store: Appearance.defaults) private var light = Palette.paper
    @AppStorage(Appearance.darkKey, store: Appearance.defaults) private var dark = Palette.leather

    var body: some View {
        WalletForm {
            picker("settings.appearance.light", choices: Palette.lightChoices, selection: $light)
            picker("settings.appearance.dark", choices: Palette.darkChoices, selection: $dark)
        }
        .id("\(light.rawValue)-\(dark.rawValue)")
        .navigationTitle(Text("settings.appearance", bundle: #bundle))
        .inlineTitleAtAccessibilitySizes()
        .onChange(of: light) { reloadWidgets() }
        .onChange(of: dark) { reloadWidgets() }
    }

    private func picker(_ title: LocalizedStringKey, choices: [Palette], selection: Binding<Palette>) -> some View {
        WalletSection {
            ForEach(choices, id: \.self) { palette in
                Button { selection.wrappedValue = palette } label: {
                    HStack {
                        Swatch(palette: palette)
                        Text(verbatim: palette.name).foregroundStyle(Color.ink)
                        Spacer()
                        if selection.wrappedValue == palette {
                            Image(systemName: "checkmark").foregroundStyle(Color.accent).accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityAddTraits(selection.wrappedValue == palette ? .isSelected : [])
            }
        } header: {
            Text(title, bundle: #bundle)
        }
    }

    private func reloadWidgets() {
        #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}

/// Page with a card on it, drawn in the palette's own colours whatever the current mode.
private struct Swatch: View {
    let palette: Palette

    var body: some View {
        let page = Surface.leather.override(in: palette, highContrast: false) ?? fallback(page: true)
        let card = Surface.paper.override(in: palette, highContrast: false) ?? fallback(page: false)
        RoundedRectangle(cornerRadius: 8).fill(page.color)
            .overlay { RoundedRectangle(cornerRadius: 3).fill(card.color).padding(7) }
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5) }
            .frame(width: 36, height: 28)
            .accessibilityHidden(true)
    }

    private func fallback(page: Bool) -> RGB {
        switch (palette, page) {
        case (.paper, true): RGB(0xEADCC4)
        case (.paper, false): RGB(0xF7F0E4)
        case (_, true): RGB(0x3A2A1C)
        default: RGB(0x4A3828)
        }
    }
}

extension RGB {
    fileprivate var color: Color { Color(red: r, green: g, blue: b) }
}
