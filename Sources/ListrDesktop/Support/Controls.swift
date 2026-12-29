import SwiftUI

extension Font {
    /// Helvetica Neue, the one face of the app.
    static func listr(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Helvetica Neue", size: size).weight(weight)
    }
}

/// Every button in the app is one of these.
struct ListrButtonStyle: ButtonStyle {
    enum Kind {
        /// The one thing to do on a screen.
        case primary
        /// Outlined, for what stands beside it.
        case secondary
        /// Bare text until hovered; filled when `isCurrent`.
        case quiet
        /// A square around a symbol.
        case icon
    }

    var kind: Kind
    var isCurrent = false
    var isLarge = false

    func makeBody(configuration: Configuration) -> some View {
        ListrButtonFace(configuration: configuration, style: self)
    }
}

extension ButtonStyle where Self == ListrButtonStyle {
    static var listrPrimary: ListrButtonStyle { ListrButtonStyle(kind: .primary) }
    static var listrPrimaryLarge: ListrButtonStyle { ListrButtonStyle(kind: .primary, isLarge: true) }
    static var listrSecondary: ListrButtonStyle { ListrButtonStyle(kind: .secondary) }
    static var listrIcon: ListrButtonStyle { ListrButtonStyle(kind: .icon) }
    static func listrQuiet(isCurrent: Bool = false) -> ListrButtonStyle { ListrButtonStyle(kind: .quiet, isCurrent: isCurrent) }
}

private struct ListrButtonFace: View {
    let configuration: ButtonStyleConfiguration
    let style: ListrButtonStyle

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.palette) private var palette
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: style.isLarge ? 9 : 7, style: .continuous)
        configuration.label
            .lineLimit(1)
            .font(.listr(style.isLarge ? 14 : 13, style.kind == .primary || style.isCurrent ? .medium : .regular))
            .foregroundStyle(foreground)
            .padding(.horizontal, padding)
            .frame(minWidth: style.kind == .icon ? 34 : nil, minHeight: style.isLarge ? 40 : style.kind == .icon ? 34 : 30)
            .background(fill, in: shape)
            .overlay { if style.kind == .secondary { shape.strokeBorder(palette.rule) } }
            .opacity(isEnabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(shape)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private var padding: CGFloat {
        switch style.kind {
        case .primary, .secondary: style.isLarge ? 18 : 12
        case .quiet: 10
        case .icon: 4
        }
    }

    private var foreground: Color {
        switch style.kind {
        case .primary: palette.ground
        case .secondary, .icon: palette.text
        case .quiet: style.isCurrent || (isHovered && isEnabled) ? palette.text : palette.secondary
        }
    }

    private var fill: Color {
        let isHovered = isHovered && isEnabled
        return switch style.kind {
        case .primary: palette.text.opacity(isHovered ? 0.88 : 1)
        case .secondary: isHovered ? palette.hover : palette.ground.opacity(0.7)
        case .quiet: style.isCurrent || isHovered ? palette.hover : .clear
        case .icon: isHovered ? palette.hover : .clear
        }
    }
}

/// A full-width row that lights up under the pointer.
struct ListrRowStyle: ButtonStyle {
    var isCurrent = false

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, isCurrent: isCurrent)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        let isCurrent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.palette) private var palette
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 10)
                .background(isCurrent || (isHovered && isEnabled) ? palette.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
    }
}

/// Track with the played part in the accent colour; the knob appears under the pointer. Drag or
/// click anywhere to set; arrow keys via VoiceOver's adjustable action.
struct LineSlider: View {
    /// What VoiceOver calls it.
    let label: String
    /// 0...1
    @Binding var value: Double

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.palette) private var palette
    @State private var isHovered = false

    var body: some View {
        GeometryReader { geo in
            let x = geo.size.width * min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(palette.text.opacity(0.16)).frame(height: 4)
                Capsule().fill(palette.accent).frame(width: x, height: 4)
                Circle()
                    .fill(palette.text)
                    .frame(width: 12, height: 12)
                    .offset(x: x - 6)
                    .opacity(isHovered && isEnabled ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    guard geo.size.width > 0 else { return }
                    value = min(max(drag.location.x / geo.size.width, 0), 1)
                }
            )
        }
        .frame(height: 18)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            value = min(max(value + (direction == .increment ? 0.05 : -0.05), 0), 1)
        }
    }
}

/// How much is done, not to be dragged.
struct ProgressLine: View {
    let value: Double
    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(palette.text.opacity(0.16))
            Capsule().fill(palette.accent).frame(width: geo.size.width * min(max(value, 0), 1))
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("Voiced")
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}

/// A button that is not on screen, for its keyboard shortcut only.
struct ShortcutButton: View {
    let title: String
    let key: KeyEquivalent
    var modifiers: EventModifiers = .command
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .keyboardShortcut(key, modifiers: modifiers)
            .opacity(0) // not .hidden(): a hidden button does not receive its shortcut
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
