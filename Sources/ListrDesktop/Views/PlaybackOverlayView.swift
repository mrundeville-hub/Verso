import SwiftUI

// The floating window: the page being read, like subtitles for the book, with the transport
// above it and a thin track below. Stays on top of other apps.
struct PlaybackOverlayView: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(OverlayStore.self) private var overlayStore
    @Environment(PlaybackStore.self) private var playbackStore
    @State private var palette = BookPalette.neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            reader
            OverlayTrack()
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
        }
        .frame(minWidth: 320, idealWidth: 400, maxWidth: 560, minHeight: 400, idealHeight: 680)
        .background(palette.ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.rule, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 24, y: 12)
        .environment(\.palette, palette)
        .task(id: book?.artSource) {
            guard let source = book?.artSource else { return }
            palette = await BookArt.load(source)?.palette ?? .neutral
        }
        .padding(24) // room for the soft shadow inside the transparent panel
    }

    private var header: some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.listr(12))
                .foregroundStyle(palette.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Group {
                icon("Back 15 seconds", "gobackward.15") { playbackStore.skip(seconds: -15) }
                icon(playbackStore.isPlaying ? "Pause" : "Play", playbackStore.isPlaying ? "pause.fill" : "play.fill") { playbackStore.togglePlayPause() }
                icon("Forward 15 seconds", "goforward.15") { playbackStore.skip(seconds: 15) }
            }
            .disabled(!playbackStore.hasLoadedChapter)
            icon("Back to the main window", "pip.exit") { overlayStore.isPresented = false }
        }
        .padding(.leading, 24)
        .padding(.trailing, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background(WindowDragHandle()) // grab the header to move the window
    }

    @ViewBuilder private var reader: some View {
        if playbackStore.currentText.isEmpty {
            Text("Open a book and press play. The text follows the voice here.")
                .font(.listr(18))
                .foregroundStyle(palette.secondary)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            PagedReader(fontSize: 22, margin: 0, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 8)
        }
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14)) }
            .buttonStyle(.listrIcon)
            .help(title)
            .accessibilityLabel(title)
    }

    private var book: Book? { libraryStore.books.first { $0.id == playbackStore.currentBookID } }

    private var title: String {
        guard let book else { return "Nothing playing" }
        return "\(book.title) · \(playbackStore.currentTitle)"
    }
}

// Track and time. Its own view so the 10 Hz clock redraws only this row.
private struct OverlayTrack: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 14) {
            LineSlider(
                label: "Position in the chapter",
                value: Binding(get: { playbackStore.progress }, set: { playbackStore.seek(to: $0) })
            )
            .disabled(!playbackStore.hasLoadedChapter)
            Text("\(playbackStore.elapsed.listrTimecode) / \(playbackStore.duration.listrTimecode)")
                .font(.listr(11))
                .monospacedDigit()
                .foregroundStyle(palette.secondary)
        }
    }
}

// Dragging this moves the window. SwiftUI content does not count as "window background"
// to AppKit, so isMovableByWindowBackground alone leaves the card stuck in place.
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { HandleView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class HandleView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}
