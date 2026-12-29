import SwiftUI

/// The player along the bottom of every screen: what is playing, the transport over a track of
/// the current chapter, then speed, sleep timer and the floating window.
struct PlayerBar: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(OverlayStore.self) private var overlayStore
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.palette) private var palette

    /// The loaded book, or the one play would go on with.
    let book: Book
    /// Space belongs to the search line while it is being typed in.
    let isTyping: Bool
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            nowPlaying
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 2) {
                transport
                ChapterTrack(resting: isLoaded ? nil : book.resumeChapter)
            }
            .frame(minWidth: 280, maxWidth: 520)
            extras
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: 84)
        .background(palette.raised)
        .overlay(alignment: .top) { palette.rule.frame(height: 1) }
    }

    private var nowPlaying: some View {
        Button(action: onOpen) {
            HStack(spacing: 11) {
                ListrCover(seed: book.title, imagePath: book.coverPath, cornerRadius: 3)
                    .frame(width: 52 * CoverImages.aspectRatio(seed: book.title, path: book.coverPath), height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.listr(13, .medium)).foregroundStyle(palette.text)
                    Text(chapterTitle).font(.listr(12)).foregroundStyle(palette.secondary)
                }
                .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open “\(book.title)”")
        .accessibilityLabel("\(book.title), \(chapterTitle)")
    }

    private var transport: some View {
        HStack(spacing: 4) {
            icon("Previous chapter", "backward.end.fill", size: 13) { play(previous) }
                .disabled(previous == nil)
            icon("Back 15 seconds", "gobackward.15", size: 17) { playbackStore.skip(seconds: -15) }
                .disabled(!isLoaded)
            Button(action: playOrPause) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16))
                    .offset(x: isPlaying ? 0 : 1) // a triangle looks centred a little to the right
                    .foregroundStyle(palette.ground)
                    .frame(width: 40, height: 40)
                    .background(palette.text, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(isTyping ? nil : KeyboardShortcut(.space, modifiers: []))
            .help(isPlaying ? "Pause  space" : "Play  space")
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
            .padding(.horizontal, 6)
            icon("Forward 15 seconds", "goforward.15", size: 17) { playbackStore.skip(seconds: 15) }
                .disabled(!isLoaded)
            icon("Next chapter", "forward.end.fill", size: 13) { play(next) }
                .disabled(next == nil)
        }
    }

    private var extras: some View {
        HStack(spacing: 2) {
            Menu {
                Picker("Speed", selection: speed) {
                    ForEach([0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { Text(Self.label($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(Self.label(conversionStore.speed)).fontWeight(.medium).monospacedDigit()
            }
            .help("Speed")
            .accessibilityLabel("Speed, \(Self.label(conversionStore.speed))")

            Menu {
                Section("Sleep timer") {
                    Toggle("Off", isOn: sleepOption(.off))
                    ForEach([15, 30, 45, 60], id: \.self) { minutes in
                        Button("\(minutes) minutes") { playbackStore.sleep(afterMinutes: minutes) }
                    }
                    Toggle("End of chapter", isOn: sleepOption(.endOfChapter))
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: playbackStore.sleepTimer == .off ? "moon" : "moon.fill").font(.system(size: 14))
                    if case .at(let deadline) = playbackStore.sleepTimer {
                        Text(deadline.formatted(date: .omitted, time: .shortened)).font(.listr(12)).monospacedDigit()
                    }
                }
            }
            .help(sleepHelp)
            .accessibilityLabel(sleepHelp)

            icon("Floating window", "pip.enter", size: 14) { overlayStore.toggle() }
                .help("Keep the text on top of other apps  ⇧⌘O")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.listrIcon)
        .fixedSize()
    }

    private func icon(_ title: String, _ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size))
        }
        .buttonStyle(.listrIcon)
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: State

    private var isLoaded: Bool { playbackStore.hasLoadedChapter(for: book.id) }
    private var isPlaying: Bool { isLoaded && playbackStore.isPlaying }
    private var chapterTitle: String { isLoaded ? playbackStore.currentTitle : book.resumeChapter?.label ?? "" }

    private var previous: Chapter? {
        guard isLoaded, let id = playbackStore.currentChapterID else { return nil }
        return book.chapter(before: id)
    }

    private var next: Chapter? {
        guard isLoaded, let id = playbackStore.currentChapterID else { return nil }
        return book.chapter(after: id)
    }

    private func playOrPause() {
        if isLoaded { playbackStore.togglePlayPause() } else { play(book.resumeChapter) }
    }

    private func play(_ chapter: Chapter?) {
        guard let chapter else { return }
        playbackStore.play(bookID: book.id, chapter: chapter, speed: conversionStore.speed)
    }

    private var speed: Binding<Double> {
        Binding(get: { conversionStore.speed }, set: { conversionStore.speed = $0; playbackStore.applySpeed($0) })
    }

    private static func label(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }

    private func sleepOption(_ timer: PlaybackStore.SleepTimer) -> Binding<Bool> {
        Binding(get: { playbackStore.sleepTimer == timer }, set: { playbackStore.sleepTimer = $0 ? timer : .off })
    }

    private var sleepHelp: String {
        switch playbackStore.sleepTimer {
        case .off: "Sleep timer"
        case .endOfChapter: "Sleep timer: stops at the end of the chapter"
        case .at(let deadline): "Sleep timer: stops at \(deadline.formatted(date: .omitted, time: .shortened))"
        }
    }
}

// The chapter's track between its two times. A view of its own so the 10 Hz playback clock
// redraws only this.
private struct ChapterTrack: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.palette) private var palette

    /// The chapter play would go on with, shown where it was left. Nil: the player has one loaded.
    let resting: Chapter?

    var body: some View {
        let duration = resting.map { $0.audioDuration ?? 0 } ?? playbackStore.duration
        let elapsed = resting.map { $0.resumePosition ?? 0 } ?? playbackStore.elapsed
        HStack(spacing: 10) {
            Text(elapsed.listrTimecode)
                .frame(width: 50, alignment: .trailing)
            LineSlider(
                label: "Position in the chapter",
                value: Binding(get: { duration > 0 ? elapsed / duration : 0 }, set: { playbackStore.seek(to: $0) })
            )
            .disabled(resting != nil)
            Text("−" + (duration - elapsed).listrTimecode)
                .frame(width: 50, alignment: .leading)
        }
        .font(.listr(11))
        .monospacedDigit()
        .foregroundStyle(palette.secondary)
    }
}
