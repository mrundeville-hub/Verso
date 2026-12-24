import AppKit
import SwiftUI

// The v5 "brackets" language: warm off-white paper, one neutral grotesk, words in square
// brackets instead of buttons and icons, 1 px rules instead of cards.
extension ListrTheme {
    static let ground = dynamic(light: 0xF5F5F1, dark: 0x121211)
    static let text = dynamic(light: 0x111110, dark: 0xECECE6)
    /// Small labels and captions: passes 4.5:1 on `ground` in both modes.
    static let secondary = dynamic(light: 0x6E6E6A, dark: 0x8A8A86)
    /// Text the voice has not reached yet.
    static let upcoming = dynamic(light: 0x8A8A86, dark: 0x7A7A76)
    /// Giant display words and text already heard. ponytail: faithful to the reference, below 3:1.
    static let faint = dynamic(light: 0xBEBEBA, dark: 0x4C4C49)
    static let rule = dynamic(light: 0xD2D2CC, dark: 0x30302E)

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

extension Font {
    /// Helvetica Neue, regular: the only face in the brackets language.
    static func listr(_ size: CGFloat) -> Font {
        .custom("Helvetica Neue", size: size)
    }
}

/// `[word]` as a button: grey until hovered or current, black when it is where you are.
struct BracketButtonStyle: ButtonStyle {
    var size: CGFloat = 14
    var isCurrent = false
    /// Giant words rest in the faint display grey, small ones in the secondary grey.
    var restColor: Color = ListrTheme.secondary

    func makeBody(configuration: Configuration) -> some View {
        BracketLabel(configuration: configuration, size: size, isCurrent: isCurrent, restColor: restColor)
    }
}

private struct BracketLabel: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let isCurrent: Bool
    let restColor: Color

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Text("[")
            configuration.label
            Text("]")
        }
        .lineLimit(1) // a bracketed word never breaks across lines
        .font(.listr(size))
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
        .opacity(configuration.isPressed ? 0.6 : 1)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private var color: Color {
        if !isEnabled { return ListrTheme.faint }
        return isCurrent || isHovered ? ListrTheme.text : restColor
    }
}

/// `[SECTION]` heading of a column.
struct BracketHeading: View {
    let title: String

    var body: some View {
        Text("[\(title.uppercased())]")
            .font(.listr(14))
            .foregroundStyle(ListrTheme.text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One-pixel rule; vertical when `axis` is .vertical.
struct HairlineRule: View {
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle()
            .fill(ListrTheme.rule)
            .frame(width: axis == .vertical ? 1 : nil, height: axis == .horizontal ? 1 : nil)
    }
}

/// Thin track, black fill, solid black knob. Drag or click anywhere to set; arrow keys via
/// VoiceOver's adjustable action. `onCommit` runs when the drag ends.
struct LineSlider: View {
    /// What VoiceOver calls it.
    let label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step: Double? = nil
    var showsKnob = true
    var onCommit: (Double) -> Void = { _ in }

    var body: some View {
        GeometryReader { geo in
            let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            let x = geo.size.width * min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(ListrTheme.rule).frame(height: 2)
                Capsule().fill(ListrTheme.text).frame(width: x, height: 2)
                if showsKnob {
                    Circle()
                        .fill(ListrTheme.text)
                        .frame(width: 13, height: 13)
                        .offset(x: x - 6.5)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard geo.size.width > 0 else { return }
                        value = snapped(drag.location.x / geo.size.width)
                    }
                    .onEnded { _ in onCommit(value) }
            )
        }
        .frame(height: 18)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(step == nil ? value.formatted(.percent.precision(.fractionLength(0))) : value.formatted())
        .accessibilityAdjustableAction { direction in
            let delta = step ?? (range.upperBound - range.lowerBound) / 20
            value = min(max(value + (direction == .increment ? delta : -delta), range.lowerBound), range.upperBound)
            onCommit(value)
        }
    }

    private func snapped(_ fraction: Double) -> Double {
        let raw = range.lowerBound + min(max(fraction, 0), 1) * (range.upperBound - range.lowerBound)
        guard let step else { return raw }
        return (raw / step).rounded() * step
    }
}

/// Label left, value right, both small; the control (if any) between them.
struct SliderRow<Control: View>: View {
    let label: String
    let value: String
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 14) {
            Text(label)
                .frame(width: 70, alignment: .leading)
            control
            Text(value)
                .monospacedDigit()
                .frame(width: 92, alignment: .trailing)
        }
        .font(.listr(11))
        .foregroundStyle(ListrTheme.secondary)
    }
}

extension TimeInterval {
    /// "8 min 32 s", "1 h 05 min".
    var listrSpoken: String {
        guard isFinite, self > 0 else { return "0 s" }
        let total = Int(self)
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        if hours > 0 { return String(format: "%d h %02d min", hours, minutes) }
        if minutes > 0 { return "\(minutes) min \(seconds) s" }
        return "\(seconds) s"
    }
}

/// The page every screen sits on: notes on the left, the main column, a 1 px rule and a
/// 290 pt sidebar. Either side column can be hidden ([hide notes] / [hide sidebar] at the top,
/// or View ▸ ⌃⌘S / ⌥⌘S); they also step aside on their own when the window narrows.
struct BracketPage<Notes: View, Main: View, Side: View>: View {
    @ViewBuilder var notes: Notes
    @ViewBuilder var main: Main
    @ViewBuilder var side: Side

    @AppStorage(PageColumns.notesKey) private var showsNotes = true
    @AppStorage(PageColumns.sidebarKey) private var showsSidebar = true

    var body: some View {
        GeometryReader { geo in
            let notesFit = geo.size.width >= 1180
            let sidebarFits = geo.size.width >= 860
            HStack(alignment: .top, spacing: 0) {
                if showsNotes && notesFit {
                    notes
                        .frame(width: 300, alignment: .topLeading)
                        .padding(.trailing, 60)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                main
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.trailing, 28)
                if showsSidebar && sidebarFits {
                    HairlineRule(axis: .vertical)
                        .ignoresSafeArea()
                    side
                        .frame(width: 290, alignment: .topLeading)
                        .padding(.leading, 18)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)
            .padding(.bottom, 28)
            .overlay(alignment: .top) {
                // On the title bar's line, right of the window buttons.
                HStack {
                    if notesFit {
                        Button(showsNotes ? "hide notes" : "show notes") { showsNotes.toggle() }
                            .help("Show or hide the notes column  ⌃⌘S")
                    }
                    Spacer()
                    if sidebarFits {
                        Button(showsSidebar ? "hide sidebar" : "show sidebar") { showsSidebar.toggle() }
                            .help("Show or hide the sidebar  ⌥⌘S")
                    }
                }
                .buttonStyle(BracketButtonStyle(size: 11))
                .padding(.leading, 92)
                .padding(.trailing, 28)
                .padding(.top, 8)
                .ignoresSafeArea()
            }
            .animation(.smooth(duration: 0.25), value: showsNotes)
            .animation(.smooth(duration: 0.25), value: showsSidebar)
        }
        .background(ListrTheme.ground.ignoresSafeArea())
    }
}

/// Which side columns are shown, shared by every screen and the View menu.
enum PageColumns {
    static let notesKey = "page.showsNotes"
    static let sidebarKey = "page.showsSidebar"
}

/// `[library]  [reading]  [voicing]  …` across the top of the main column.
struct BracketNav<Trailing: View>: View {
    enum Place { case library, reading, voicing }

    let current: Place
    let onLibrary: () -> Void
    /// Nil disables [reading]: nothing has been opened or played yet.
    let onReading: (() -> Void)?
    let onVoicing: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Button("library", action: onLibrary)
                .buttonStyle(BracketButtonStyle(isCurrent: current == .library))
                .keyboardShortcut("1", modifiers: .command)
                .help("The library  ⌘1")
            Spacer()
            Button("reading") { onReading?() }
                .buttonStyle(BracketButtonStyle(isCurrent: current == .reading))
                .disabled(onReading == nil)
                .keyboardShortcut("2", modifiers: .command)
                .help("The book you are listening to  ⌘2")
            Spacer()
            Button("voicing", action: onVoicing)
                .buttonStyle(BracketButtonStyle(isCurrent: current == .voicing))
                .keyboardShortcut("3", modifiers: .command)
                .help("Voices and the voicing queue  ⌘3")
            Spacer()
            trailing
            Spacer()
        }
        .buttonStyle(BracketButtonStyle())
        .font(.listr(14))
        .padding(.top, 36)
    }
}

/// Small grey caption that leaves the page: `[Preferences]`, underlined, at the foot of a sidebar.
struct PreferencesLink: View {
    var body: some View {
        HStack {
            Spacer()
            SettingsLink {
                Text("[Preferences]").underline()
            }
            .buttonStyle(.plain)
            .font(.listr(14))
            .foregroundStyle(ListrTheme.secondary)
        }
    }
}
