import SwiftUI

// One open book, in the brackets language: notes and contents on the left, the page being read
// in the middle with the transport as words under it, and on the right where you are in the
// book (a dot per chapter), speed and sleep, and the book itself.
struct BookView: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(PlaybackStore.self) private var playbackStore

    let book: Book
    let onBack: () -> Void
    let onRemove: () -> Void
    let onVoicing: () -> Void

    @State private var isConfirmingRegenerate = false

    var body: some View {
        BracketPage {
            notes
        } main: {
            page
        } side: {
            sidebar
        }
        .navigationTitle(book.title)
        .background {
            // Esc goes back. A hidden button, not .onExitCommand: nothing on this page takes
            // keyboard focus, and the exit command only reaches a focused view.
            Button("Back", action: onBack)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .confirmationDialog(
            "Regenerate audio for “\(book.title)”?",
            isPresented: $isConfirmingRegenerate,
            titleVisibility: .visible
        ) {
            Button("Regenerate", role: .destructive) {
                if playbackStore.currentBookID == book.id {
                    playbackStore.unload()
                }
                libraryStore.regenerateSelectedBook(configuration: conversionStore.activeConfiguration)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every chapter is converted again with the voice chosen in Settings, and keeps its current audio until the new one is ready.")
        }
    }

    // MARK: Left: notes and contents

    private var notes: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Verso")
            Text("\(book.title), \(book.author).\n\(readyCount) of \(book.chapters.count) chapters voiced on this Mac.")
            Text("Click any word to hear it from there.\n[space] plays and pauses.\n[esc] goes back to the library.")
                .foregroundStyle(ListrTheme.secondary)

            Spacer(minLength: 24)

            HairlineRule().frame(width: 230)
            Text("Contents").underline()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(book.chapters) { chapter in
                        ContentsRow(chapter: chapter, isActive: activeChapterID == chapter.id) { play(chapter) }
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: 240)
        }
        .font(.listr(14))
        .foregroundStyle(ListrTheme.text)
        .padding(.top, 36)
    }

    // MARK: Middle: the page and the transport

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            navigation

            Text(isLoaded ? playbackStore.currentTitle.uppercased() : book.author.uppercased())
                .font(.listr(11))
                .foregroundStyle(ListrTheme.secondary)
                .lineLimit(1)
                .padding(.top, 34)

            if isReading {
                PagedReader(fontSize: 32, margin: 0, alignment: .leading)
                    .padding(.top, 18)
                    .transition(.opacity)
            } else {
                cover
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 18)
                    .transition(.opacity)
            }

            BookTransport(book: book, onConvert: convert)
                .padding(.top, 12)
        }
        .animation(.smooth(duration: 0.3), value: isReading)
    }

    private var navigation: some View {
        BracketNav(current: .reading, onLibrary: onBack, onReading: {}, onVoicing: onVoicing) {
            conversionControl
        }
    }

    // Conversion in one place: progress with [stop] while it runs, [voice the rest] when the
    // book is only partly done, nothing once it is finished.
    @ViewBuilder private var conversionControl: some View {
        if libraryStore.isConvertingSelectedBook {
            HStack(spacing: 10) {
                Text("voicing \(libraryStore.voicedCount(book)) of \(book.chapters.count)")
                    .monospacedDigit()
                    .foregroundStyle(ListrTheme.text)
                    .contentTransition(.numericText())
                Button("stop") { libraryStore.cancelConversion() }
                    .help("Stop voicing. Finished chapters are kept.")
            }
            .animation(.snappy, value: libraryStore.voicedCount(book))
        } else if libraryStore.conversionQueue.contains(book.id) {
            Text("waiting in the queue")
                .foregroundStyle(ListrTheme.secondary)
                .help("Starts when the books ahead of it in the queue are done")
        } else if libraryStore.canConvertSelectedBook, book.resumeChapter != nil {
            Button("voice the rest", action: convert)
                .help("\(book.chapters.count - readyCount) chapters are not voiced yet")
        }
    }

    // Before anything plays: the title, set large, where the page will be.
    private var cover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(book.title)
                .font(.listr(56))
                .foregroundStyle(ListrTheme.text)
                .lineLimit(3)
            Text(book.author)
                .font(.listr(20))
                .foregroundStyle(ListrTheme.secondary)
            if let error = book.chapters.compactMap(\.lastError).first {
                Text(error)
                    .font(.listr(13))
                    .foregroundStyle(.red)
                    .lineLimit(4)
                    .textSelection(.enabled)
                    .padding(.top, 12)
            }
        }
    }

    // MARK: Right: where you are, speed and sleep, the book

    private var sidebar: some View {
        @Bindable var conversionStore = conversionStore

        return VStack(alignment: .leading, spacing: 0) {
            BracketHeading(title: "Where you are")
                .padding(.top, 36)

            ChapterDots(book: book, activeChapterID: activeChapterID, isPlaying: playbackStore.isPlaying, onPlay: play)
                .padding(.top, 18)

            VStack(spacing: 6) {
                SliderRow(label: "Speed", value: Self.speedLabel(conversionStore.speed)) {
                    LineSlider(label: "Speed", value: $conversionStore.speed, range: 0.75...2, step: 0.25) { playbackStore.applySpeed($0) }
                }
                SleepRow()
                HStack {
                    Text("A dot is a chapter")
                    Spacer()
                    Text("\(readyCount)/\(book.chapters.count) voiced").monospacedDigit()
                }
                .font(.listr(11))
                .foregroundStyle(ListrTheme.secondary)
            }
            .padding(.top, 14)

            HairlineRule().padding(.vertical, 28)

            BracketHeading(title: "This book")
            HStack(alignment: .top, spacing: 16) {
                ListrCover(seed: book.title, imagePath: book.coverPath, cornerRadius: 0)
                    .frame(width: 124, height: 166)
                VStack(spacing: 8) {
                    detail("Chapters", "\(book.chapters.count)")
                    detail("Voiced", "\(readyCount)")
                    detail("Length", book.durationLabel)
                }
            }
            .padding(.top, 18)
            Text(book.title)
                .font(.listr(14))
                .foregroundStyle(ListrTheme.text)
                .padding(.top, 12)
            Text(book.author)
                .font(.listr(14))
                .foregroundStyle(ListrTheme.secondary)

            HStack(spacing: 14) {
                Button("REGENERATE AUDIO") { isConfirmingRegenerate = true }
                    .disabled(!libraryStore.canRegenerateSelectedBook)
                Button("REMOVE", action: onRemove)
            }
            .buttonStyle(BracketButtonStyle(size: 11))
            .padding(.top, 14)

            Spacer(minLength: 20)

            PreferencesLink()
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(ListrTheme.secondary)
            Spacer()
            Text(value).foregroundStyle(ListrTheme.text).monospacedDigit()
        }
        .font(.listr(11))
    }

    private static func speedLabel(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }

    // MARK: State

    private var isLoaded: Bool { playbackStore.hasLoadedChapter(for: book.id) }

    private var isReading: Bool { isLoaded && !playbackStore.currentText.isEmpty }

    private var activeChapterID: Chapter.ID? { isLoaded ? playbackStore.currentChapterID : nil }

    private var readyCount: Int { book.chapters.filter { $0.status == .ready }.count }

    private func play(_ chapter: Chapter) {
        guard chapter.isReady, chapter.id != activeChapterID else { return }
        playbackStore.play(bookID: book.id, chapter: chapter, speed: conversionStore.speed)
    }

    private func convert() {
        libraryStore.convertSelectedBook(configuration: conversionStore.activeConfiguration)
    }
}

// Giant [pause] / [play], time left, the chapter track and the skips. A view of its own so the
// 10 Hz playback clock redraws only this, not the page.
private struct BookTransport: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(OverlayStore.self) private var overlayStore
    @Environment(PlaybackStore.self) private var playbackStore

    let book: Book
    let onConvert: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .lastTextBaseline) {
                main
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if isLoaded {
                        Text("\((playbackStore.duration - playbackStore.elapsed).listrSpoken) left in this chapter")
                        Text("Chapter \(chapterNumber) of \(book.chapters.count)")
                    } else {
                        Text(status)
                    }
                }
                .font(.listr(11))
                .foregroundStyle(ListrTheme.secondary)
                .multilineTextAlignment(.trailing)
            }

            HStack(spacing: 18) {
                Text(isLoaded ? playbackStore.currentTitle : (book.resumeChapter?.title ?? "—"))
                    .lineLimit(1)
                    .frame(width: 120, alignment: .leading)
                LineSlider(label: "Position in the chapter", value: seekBinding, showsKnob: isLoaded)
                    .disabled(!isLoaded)
                Text("\(elapsed.listrTimecode) / \(duration.listrTimecode)")
                    .monospacedDigit()
                    .frame(width: 96, alignment: .trailing)
            }
            .font(.listr(11))
            .foregroundStyle(ListrTheme.secondary)

            HStack(spacing: 16) {
                Button("−15 s") { playbackStore.skip(seconds: -15) }.disabled(!isLoaded)
                Button("+15 s") { playbackStore.skip(seconds: 15) }.disabled(!isLoaded)
                Spacer()
                Button("floating window") { overlayStore.toggle() }
                    .help("Keep the text on top of other apps  ⇧⌘O")
                Spacer()
                Button("prev chapter") { play(previous) }.disabled(previous == nil)
                Button("next chapter") { play(next) }.disabled(next == nil)
            }
            .buttonStyle(BracketButtonStyle())
        }
    }

    @ViewBuilder private var main: some View {
        if isLoaded || book.resumeChapter != nil {
            Button(isLoaded && playbackStore.isPlaying ? "pause" : "play") {
                if isLoaded {
                    playbackStore.togglePlayPause()
                } else {
                    play(book.resumeChapter)
                }
            }
            .buttonStyle(BracketButtonStyle(size: 88, restColor: ListrTheme.faint))
            .keyboardShortcut(.space, modifiers: [])
        } else if libraryStore.isConvertingSelectedBook {
            Text("[voicing the first chapter]")
                .font(.listr(40))
                .foregroundStyle(ListrTheme.faint)
        } else if libraryStore.canConvertSelectedBook {
            Button("convert to audio", action: onConvert)
                .buttonStyle(BracketButtonStyle(size: 64, restColor: ListrTheme.faint))
        } else {
            Text("[waiting in the queue]")
                .font(.listr(40))
                .foregroundStyle(ListrTheme.faint)
        }
    }

    private var status: String {
        if let chapter = book.resumeChapter, (chapter.resumePosition ?? 0) > 0 {
            return "Continues in “\(chapter.title)”"
        }
        if book.resumeChapter != nil { return "Starts at the first chapter" }
        if libraryStore.isConvertingSelectedBook { return "You can listen as soon as it is ready" }
        return "Read by the \(conversionStore.selectedEngine.title) voice. Chapters unlock one by one."
    }

    private var isLoaded: Bool { playbackStore.hasLoadedChapter(for: book.id) }
    private var elapsed: TimeInterval { isLoaded ? playbackStore.elapsed : 0 }
    private var duration: TimeInterval { isLoaded ? playbackStore.duration : 0 }

    private var seekBinding: Binding<Double> {
        Binding(get: { isLoaded ? playbackStore.progress : 0 }, set: { playbackStore.seek(to: $0) })
    }

    private var chapterNumber: Int {
        (book.chapters.firstIndex { $0.id == playbackStore.currentChapterID } ?? 0) + 1
    }

    private var previous: Chapter? {
        guard isLoaded, let id = playbackStore.currentChapterID else { return nil }
        return book.chapter(before: id)
    }

    private var next: Chapter? {
        guard isLoaded, let id = playbackStore.currentChapterID else { return nil }
        return book.chapter(after: id)
    }

    private func play(_ chapter: Chapter?) {
        guard let chapter else { return }
        playbackStore.play(bookID: book.id, chapter: chapter, speed: conversionStore.speed)
    }
}

// The whole book as dots, one per chapter, inside a ruled box: big for the one playing, solid
// when voiced, a ring while being voiced, faint until then. Click a voiced dot to play it.
private struct ChapterDots: View {
    let book: Book
    let activeChapterID: Chapter.ID?
    let isPlaying: Bool
    let onPlay: (Chapter) -> Void

    private static let perRow = 20
    private let columns = Array(repeating: GridItem(.fixed(9), spacing: 3), count: perRow)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 9) {
                ForEach(book.chapters) { chapter in
                    Button { onPlay(chapter) } label: { dot(chapter) }
                        .buttonStyle(.plain)
                        .disabled(!chapter.isReady)
                        .help("\(chapter.index). \(chapter.title)")
                        .accessibilityLabel("\(chapter.title), \(chapter.status.rawValue)")
                }
            }
            .padding(12)
        }
        .scrollIndicators(.never)
        .frame(height: min(200, CGFloat((book.chapters.count + Self.perRow - 1) / Self.perRow) * 18 + 24))
        .overlay(Rectangle().strokeBorder(ListrTheme.rule, lineWidth: 1))
    }

    @ViewBuilder private func dot(_ chapter: Chapter) -> some View {
        Group {
            if chapter.id == activeChapterID {
                Circle().fill(ListrTheme.text).frame(width: 9, height: 9)
            } else {
                switch chapter.status {
                case .ready: Circle().fill(ListrTheme.text).frame(width: 4, height: 4)
                case .converting: Circle().strokeBorder(ListrTheme.text, lineWidth: 1).frame(width: 7, height: 7)
                case .failed: Circle().fill(.red).frame(width: 4, height: 4)
                case .pending: Circle().fill(ListrTheme.faint).frame(width: 3, height: 3)
                }
            }
        }
        .frame(width: 9, height: 9)
        .contentShape(Rectangle())
    }
}

// Sleep timer as a slider: off, then 15 to 60 minutes; [END OF CHAPTER] beside it.
private struct SleepRow: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @State private var minutes: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SliderRow(label: "Sleep timer", value: label) {
                LineSlider(label: "Sleep timer, minutes", value: $minutes, range: 0...60, step: 15) { value in
                    if value == 0 {
                        playbackStore.sleepTimer = .off
                    } else {
                        playbackStore.sleep(afterMinutes: Int(value))
                    }
                }
            }
            HStack {
                Spacer()
                Button("END OF CHAPTER") { playbackStore.sleepTimer = .endOfChapter }
                    .buttonStyle(BracketButtonStyle(size: 11, isCurrent: playbackStore.sleepTimer == .endOfChapter))
            }
        }
        .onChange(of: playbackStore.sleepTimer, initial: true) { _, timer in
            if case .at = timer { return }
            minutes = 0
        }
    }

    private var label: String {
        switch playbackStore.sleepTimer {
        case .off: "off"
        case .endOfChapter: "end of chapter"
        case .at(let deadline): "until \(deadline.formatted(date: .omitted, time: .shortened))"
        }
    }
}

private struct ContentsRow: View {
    let chapter: Chapter
    let isActive: Bool
    let onPlay: () -> Void

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 6) {
                Text("\(chapter.index). \(chapter.title)").lineLimit(1)
                if chapter.status == .converting { Text("· voicing") }
                if chapter.status == .failed { Text("· failed").foregroundStyle(.red) }
            }
            .font(.listr(14))
            .foregroundStyle(color)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!chapter.isReady)
        .help(chapter.lastError ?? (chapter.isReady ? "Play this chapter" : "Not voiced yet"))
    }

    private var color: Color {
        if isActive { return ListrTheme.text }
        return chapter.isReady ? ListrTheme.secondary : ListrTheme.faint
    }
}
