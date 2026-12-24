import SwiftUI

// The floating window: the page being read, like subtitles for the book, with the transport as
// bracketed words above it and a thin track below. Stays on top of other apps.
struct PlaybackOverlayView: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(OverlayStore.self) private var overlayStore
    @Environment(PlaybackStore.self) private var playbackStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            reader
            OverlayTrack()
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
        }
        .frame(minWidth: 320, idealWidth: 400, maxWidth: 560, minHeight: 400, idealHeight: 680)
        .background(ListrTheme.ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ListrTheme.rule, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 24, y: 12)
        .padding(24) // room for the soft shadow inside the transparent panel
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title)
                .font(.listr(11))
                .foregroundStyle(ListrTheme.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("−15") { playbackStore.skip(seconds: -15) }
                .disabled(!playbackStore.hasLoadedChapter)
            Button(playbackStore.isPlaying ? "pause" : "play") { playbackStore.togglePlayPause() }
                .buttonStyle(BracketButtonStyle(isCurrent: true))
                .disabled(!playbackStore.hasLoadedChapter)
            Button("+15") { playbackStore.skip(seconds: 15) }
                .disabled(!playbackStore.hasLoadedChapter)
            Button("close") { overlayStore.isPresented = false }
                .help("Close and return to the main window")
        }
        .buttonStyle(BracketButtonStyle())
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 10)
        .background(WindowDragHandle()) // grab the header to move the window
    }

    @ViewBuilder private var reader: some View {
        if playbackStore.currentText.isEmpty {
            Text("Open a book and press [play]. The text follows the voice here.")
                .font(.listr(18))
                .foregroundStyle(ListrTheme.secondary)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            PagedReader(fontSize: 22, margin: 0, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 8)
        }
    }

    private var title: String {
        guard let book = libraryStore.books.first(where: { $0.id == playbackStore.currentBookID }) else {
            return "Nothing playing"
        }
        return "\(book.title) · \(playbackStore.currentTitle)"
    }
}

// Track and time. Its own view so the 10 Hz clock redraws only this row.
private struct OverlayTrack: View {
    @Environment(PlaybackStore.self) private var playbackStore

    var body: some View {
        HStack(spacing: 14) {
            LineSlider(
                label: "Position in the chapter",
                value: Binding(get: { playbackStore.progress }, set: { playbackStore.seek(to: $0) }),
                showsKnob: playbackStore.hasLoadedChapter
            )
            .disabled(!playbackStore.hasLoadedChapter)
            Text("\(playbackStore.elapsed.listrTimecode) / \(playbackStore.duration.listrTimecode)")
                .font(.listr(11))
                .monospacedDigit()
                .foregroundStyle(ListrTheme.secondary)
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
