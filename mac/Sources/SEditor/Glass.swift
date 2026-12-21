import SwiftUI

// Liquid Glass (macOS 26+) with the earlier frosted-material look as the fallback on macOS 14–15.
// Same file lives in mac/ and mac-teacher/.

@available(macOS 26.0, *)
private func makeGlass(tint: Color?, interactive: Bool) -> Glass {
    var g = Glass.regular
    if let tint { g = g.tint(tint) }
    if interactive { g = g.interactive() }
    return g
}

extension View {
    /// A Liquid Glass surface (rounded rectangle). Pass `interactive` for things that react to the pointer.
    @ViewBuilder
    func glassSurface(cornerRadius r: CGFloat = 16, tint: Color? = nil, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        if #available(macOS 26.0, *) {
            self.glassEffect(makeGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .background((tint ?? .clear).opacity(0.25), in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.14)))
        }
    }

    /// A Liquid Glass capsule (pills, toasts, badges).
    @ViewBuilder
    func glassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(makeGlass(tint: tint, interactive: interactive), in: Capsule())
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
                .background((tint ?? .clear).opacity(0.3), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
        }
    }

    /// `.glass` / `.glassProminent` buttons on macOS 26+, `.bordered` / `.borderedProminent` before.
    @ViewBuilder
    func glassButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent).buttonBorderShape(.capsule) } else { self.buttonStyle(.glass).buttonBorderShape(.capsule) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule) } else { self.buttonStyle(.bordered).buttonBorderShape(.capsule) }
        }
    }
}

/// Lets nearby glass shapes blend and morph into each other (macOS 26+); a plain container before that.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: () -> Content
    var body: some View {
        if #available(macOS 26.0, *) { GlassEffectContainer(spacing: spacing) { content() } } else { content() }
    }
}

extension View {
    /// Pill-shaped text field: use after `.textFieldStyle(.plain)`.
    func roundField(horizontal: CGFloat = 14, vertical: CGFloat = 7) -> some View {
        self.padding(.horizontal, horizontal).padding(.vertical, vertical)
            .background(.white.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
    }
    /// Pill-shaped chip behind small controls (steppers, pickers).
    func roundChip() -> some View { self.background(.white.opacity(0.08), in: Capsule()) }
}

/// A pill-shaped dropdown: a glass capsule you click to pick from an inline menu.
struct CapsuleMenu<Tag: Hashable, Content: View>: View {
    @Binding var selection: Tag
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        Menu {
            Picker("", selection: $selection) { content() }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 8) {
                Text(title).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.7)
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .padding(.horizontal, 14).padding(.vertical, 7)
        .glassCapsule(interactive: true)
        .overlay(Capsule().strokeBorder(.white.opacity(0.28)))
    }
}
