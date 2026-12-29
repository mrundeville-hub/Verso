import SwiftUI

/// One open book. Its cover stands on the left behind ribbed glass; on the right is the page
/// being read, or, until something plays, the book's own page with its voice and chapters.
struct BookView: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.palette) private var palette

    let book: Book
    let art: BookArt?
    let onBack: () -> Void
    let onDeleteAudio: () -> Void
    let onRemove: () -> Void

    @State private var showsContents = false
    @State private var isConfirmingRegenerate = false
    /// The cover steps back once you have settled into reading.
    @State private var isSettled = false
    @State private var lastMove = Date()

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                GlassPanel(art: art, isReading: isLoaded)
                    .overlay { palette.ground.opacity(isSettled && !showsContents ? 0.62 : 0).allowsHitTesting(false) }
                    .overlay { if isLoaded, showsContents { contents.transition(.opacity) } }
                    .overlay(alignment: .top) {
                        LinearGradient(colors: [palette.ground.opacity(0.85), palette.ground.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 96)
                            .allowsHitTesting(false)
                    }
                    .frame(width: min(max(geo.size.width * 0.34, 200), 520))
                    .clipped()
                if isLoaded {
                    reading
                } else {
                    BookPage(book: book, onPlay: play, onVoice: voice, onDeleteAudio: onDeleteAudio) { moreMenu }
                }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: showsContents)
        .animation(.easeInOut(duration: isSettled ? 1.2 : 0.25), value: isSettled)
        .onContinuousHover { _ in
            lastMove = Date()
            if isSettled { isSettled = false }
        }
        .task(id: isReadingAlong) {
            isSettled = false
            lastMove = Date()
            while isReadingAlong, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if !isSettled, Date().timeIntervalSince(lastMove) > 4 { isSettled = true }
            }
        }
        .confirmationDialog(
            "Voice “\(book.title)” again?",
            isPresented: $isConfirmingRegenerate,
            titleVisibility: .visible
        ) {
            Button("Voice again", role: .destructive) {
                if playbackStore.currentBookID == book.id {
                    playbackStore.unload()
                }
                libraryStore.regenerateSelectedBook(configuration: conversionStore.activeConfiguration)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every chapter is voiced again with the voice chosen in Voices, and keeps its current audio until the new one is ready.")
        }
    }

    // MARK: Reading

    private var reading: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                Button { showsContents.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "list.bullet").font(.system(size: 12))
                        Text(playbackStore.currentTitle)
                    }
                }
                .buttonStyle(.listrQuiet(isCurrent: showsContents))
                .help(showsContents ? "Hide the contents" : "Show the contents")
                Spacer(minLength: 12)
                TextSizeMenu()
                moreMenu
            }
            .padding(.horizontal, -10)
            ReadingPage()
        }
        .padding(.top, TopBar.height + 8)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Contents").padding(.leading, 10)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(book.chapters) { chapter in
                            ChapterRow(chapter: chapter, isActive: chapter.id == playbackStore.currentChapterID) { play(chapter) }
                                .id(chapter.id)
                        }
                    }
                    .padding(.bottom, 16)
                }
                .onAppear { scroll.scrollTo(playbackStore.currentChapterID, anchor: .center) }
            }
        }
        .padding(.top, TopBar.height + 16)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.ground)
    }

    private var moreMenu: some View {
        Menu {
            if let done = resumeVoicingLabel {
                Button(done, action: voice)
            }
            Button("Voice again…") { isConfirmingRegenerate = true }
                .disabled(!libraryStore.canRegenerateSelectedBook)
            if let path = book.sourcePath, FileManager.default.fileExists(atPath: path) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            }
            Divider()
            if libraryStore.canDeleteAudio(book) {
                Button("Delete Audio…", role: .destructive, action: onDeleteAudio)
            }
            Button("Remove from Library…", role: .destructive, action: onRemove)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.listrIcon)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }

    private var resumeVoicingLabel: String? {
        guard case .playable(isComplete: false) = libraryStore.stage(of: book), libraryStore.canConvert(book) else { return nil }
        return "Voice the other \(book.chapters.count - libraryStore.voicedCount(book)) chapters"
    }

    // MARK: State

    private var isLoaded: Bool { playbackStore.hasLoadedChapter(for: book.id) }
    private var isReadingAlong: Bool { isLoaded && playbackStore.isPlaying }

    private func play(_ chapter: Chapter) {
        guard chapter.isReady, !(isLoaded && chapter.id == playbackStore.currentChapterID) else { return }
        playbackStore.play(bookID: book.id, chapter: chapter, speed: conversionStore.speed)
    }

    private func voice() {
        libraryStore.convert(bookIDs: [book.id], configuration: conversionStore.activeConfiguration)
    }
}

// What you have heard of the chapter is clear, what is ahead is behind the glass. A view of its
// own so the 10 Hz playback clock redraws only this.
private struct GlassPanel: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.palette) private var palette

    let art: BookArt?
    let isReading: Bool

    var body: some View {
        GeometryReader { geo in
            let edge = isReading ? geo.size.width * playbackStore.progress : 0
            ZStack(alignment: .leading) {
                palette.raised
                if let art {
                    picture(art.glass, in: geo.size)
                    picture(art.clear, in: geo.size)
                        .mask(alignment: .leading) { Rectangle().frame(width: edge) }
                    Rectangle()
                        .fill(.white.opacity(0.7))
                        .frame(width: 1)
                        .shadow(color: .black.opacity(0.4), radius: 1)
                        .offset(x: edge)
                        .opacity(isReading ? 1 : 0)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func picture(_ image: CGImage, in size: CGSize) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
    }
}

// The size is read here, so changing it lays out the page and nothing else.
private struct ReadingPage: View {
    @AppStorage(TextSizeMenu.key) private var size = TextSizeMenu.standard

    var body: some View {
        PagedReader(fontSize: size, margin: 0, alignment: .leading)
    }
}

private struct TextSizeMenu: View {
    static let key = "reader.fontSize"
    static let standard = 24.0

    @AppStorage(key) private var size = standard

    var body: some View {
        Menu {
            Picker("Text size", selection: $size) {
                Text("Small").tag(19.0)
                Text("Medium").tag(Self.standard)
                Text("Large").tag(30.0)
                Text("Extra large").tag(38.0)
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "textformat.size").font(.system(size: 14))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.listrIcon)
        .fixedSize()
        .help("Text size")
        .accessibilityLabel("Text size")
    }
}

// The book before it plays: what to do with it, then its chapters.
private struct BookPage<More: View>: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(\.palette) private var palette

    let book: Book
    let onPlay: (Chapter) -> Void
    let onVoice: () -> Void
    let onDeleteAudio: () -> Void
    @ViewBuilder let more: More

    @State private var preview = VoicePreviewService()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    Text(book.title)
                        .font(.listr(46, .bold))
                        .tracking(-1.3)
                        .lineSpacing(-4)
                        .foregroundStyle(palette.text)
                        .lineLimit(4)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: 620, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    more.padding(.top, 10)
                }
                Text(book.author).font(.listr(16)).foregroundStyle(palette.secondary).padding(.top, 8)

                actions.padding(.top, 28)

                if let error = preview.errorMessage ?? book.chapters.compactMap(\.lastError).first {
                    Text(error)
                        .font(.listr(13))
                        .foregroundStyle(.red)
                        .lineLimit(4)
                        .textSelection(.enabled)
                        .padding(.top, 12)
                }

                SectionTitle(book.chapters.count == 1 ? "1 chapter" : "\(book.chapters.count) chapters")
                    .padding(.top, 30)
                    .padding(.bottom, 6)
                LazyVStack(spacing: 0) {
                    ForEach(book.chapters) { chapter in
                        ChapterRow(chapter: chapter, isActive: false) { onPlay(chapter) }
                            .overlay(alignment: .top) { palette.rule.frame(height: 1).padding(.horizontal, 10) }
                    }
                }
                .padding(.horizontal, -10)
            }
            .padding(.top, TopBar.height + 24)
            .padding(.horizontal, 32)
            .padding(.bottom, 32)
        }
    }

    @ViewBuilder private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let chapter = book.resumeChapter {
                HStack(spacing: 14) {
                    Button { onPlay(chapter) } label: {
                        Label(book.timeLeft == nil ? "Listen" : "Resume", systemImage: "play.fill")
                    }
                    .buttonStyle(.listrPrimaryLarge)
                    Text(chapter.label).font(.listr(13)).foregroundStyle(palette.secondary).lineLimit(1)
                    if libraryStore.canDeleteAudio(book) {
                        Button("Delete audio…", action: onDeleteAudio)
                            .buttonStyle(ListrButtonStyle(kind: .secondary, isLarge: true))
                            .help("Free the space once you have finished listening. The book stays.")
                    }
                }
            }
            switch libraryStore.stage(of: book) {
            case .voicing(let done, let total):
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Voicing \(done) of \(total)").font(.listr(14, .medium)).monospacedDigit().foregroundStyle(palette.text)
                        Spacer()
                        Button("Stop") { libraryStore.cancelConversion() }
                            .buttonStyle(.listrSecondary)
                            .help("Stop voicing and clear the queue. Finished chapters are kept.")
                    }
                    ProgressLine(value: book.progress)
                    if book.resumeChapter == nil { note("You can start listening as soon as the first chapter is ready.") }
                }
                .frame(maxWidth: 460)
            case .waiting:
                note("Waiting in the queue. Voicing starts when the books ahead of it are done.")
            case .unvoiced:
                voiceBox(button: "Voice this book", style: .listrPrimaryLarge)
                note("You can start listening as soon as the first chapter is ready. Quit any time, voicing picks up where it stopped.")
            case .playable(isComplete: false):
                voiceBox(button: "Voice the rest", style: ListrButtonStyle(kind: .secondary, isLarge: true))
            case .playable(isComplete: true):
                EmptyView()
            }
        }
    }

    private func voiceBox(button: String, style: ListrButtonStyle) -> some View {
        let options = conversionStore.voiceOptions
        let current = options.first { $0.choice == conversionStore.voiceChoice }
        return HStack(spacing: 8) {
            SampleButton(voice: current?.name ?? "the voice", isPreparing: preview.isRunning) {
                Task { await preview.play(configuration: conversionStore.activeConfiguration) }
            }
            .disabled(preview.isRunning)
            Menu {
                Picker("Voice", selection: Binding(get: { conversionStore.voiceChoice }, set: { conversionStore.select($0) })) {
                    ForEach(options) { Text($0.isOnline ? "\($0.name), online" : $0.name).tag($0.choice) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current?.name ?? "Choose a voice").font(.listr(14, .medium)).foregroundStyle(palette.text)
                        Text(current?.detail ?? "").font(.listr(12)).foregroundStyle(palette.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(palette.secondary)
                }
                .frame(height: 44)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ListrRowStyle())
            .accessibilityLabel("Voice, \(current?.name ?? "none")")
            Button(button, action: onVoice).buttonStyle(style)
        }
        .padding(8)
        .background(palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.rule) }
        .frame(maxWidth: 460)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.listr(13))
            .lineSpacing(3)
            .foregroundStyle(palette.secondary)
            .frame(maxWidth: 460, alignment: .leading)
    }
}

private struct ChapterRow: View {
    @Environment(\.palette) private var palette

    let chapter: Chapter
    let isActive: Bool
    let onPlay: () -> Void

    var body: some View {
        let isReady = chapter.isReady
        Button(action: onPlay) {
            HStack(spacing: 10) {
                Text(chapter.label)
                    .font(.listr(13, isActive ? .medium : .regular))
                    .foregroundStyle(isActive ? palette.accent : isReady ? palette.text : palette.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                trailing
            }
            .frame(height: 36)
        }
        .buttonStyle(ListrRowStyle(isCurrent: isActive))
        .disabled(!isReady)
        .help(chapter.lastError ?? (isReady ? "Play “\(chapter.label)”" : "\(chapter.label): not voiced yet"))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    @ViewBuilder private var trailing: some View {
        switch chapter.status {
        case .converting: Text("Voicing").font(.listr(12)).foregroundStyle(palette.accent)
        case .failed: Text("Failed").font(.listr(12)).foregroundStyle(.red)
        case .ready: Text((chapter.audioDuration ?? 0).listrTimecode).font(.listr(12)).monospacedDigit().foregroundStyle(palette.faint)
        case .pending: EmptyView()
        }
    }
}
