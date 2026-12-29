import SwiftUI

/// Where the window is.
private enum Screen: Equatable {
    case library, voices, stats
    case book(Book.ID)
}

// One window: a screen between the top bar and the player, all in the colours of one book.
struct ContentView: View {
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(PlaybackStore.self) private var playbackStore
    @State private var screen = Screen.library
    // Remembered across launches: the app reopens on the book you were listening to.
    @AppStorage("library.openBookID") private var openBookIDString = ""
    @State private var isImporterPresented = false
    @State private var bookPendingRemoval: Book?
    @State private var bookPendingAudioDeletion: Book?
    @State private var query = ""
    @FocusState private var isSearchFocused: Bool
    @State private var art: BookArt?

    private var openBook: Book? {
        guard case .book(let id) = screen else { return nil }
        return libraryStore.books.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(DeleteAudioDialog(book: $bookPendingAudioDeletion))
                TopBar(
                    current: place, canRead: listeningBook != nil, isOverCover: openBook != nil,
                    query: $query, isSearchFocused: $isSearchFocused, onGo: go, onImport: { isImporterPresented = true }
                )
            }
            if let book = listeningBook {
                PlayerBar(book: book, isTyping: isSearchFocused) { open(book) }
            }
        }
        .ignoresSafeArea(edges: .top) // the top bar shares its line with the window buttons
        .background(palette.ground.ignoresSafeArea())
        .background {
            ShortcutButton(title: "Search", key: "f") { isSearchFocused = true }
            if openBook != nil, !isSearchFocused {
                ShortcutButton(title: "Back", key: .escape, modifiers: []) { screen = .library }
            }
        }
        .environment(\.palette, palette)
        .tint(palette.accent)
        .animation(.smooth(duration: 0.2), value: screen)
        .focusedSceneValue(\.isAddingBook, $isImporterPresented)
        .task(id: themeBook?.artSource) {
            guard let source = themeBook?.artSource else { return }
            let loaded = await BookArt.load(source)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { art = loaded } }
        }
        .onChange(of: query) { _, text in
            if !text.isEmpty { screen = .library } // the shelf shows what was found
        }
        .onChange(of: screen) { _, screen in
            switch screen {
            case .book(let id): openBookIDString = id.uuidString
            case .library: openBookIDString = ""
            case .voices, .stats: break
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let books = urls.filter { BookFormat.detect(from: $0) != nil }
            guard !books.isEmpty else { return false }
            importBooks(from: books)
            return true
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: BookFormat.supportedTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                importBooks(from: urls)
            case .failure(let error):
                libraryStore.importError = error.localizedDescription
            }
        }
        .confirmationDialog(
            "Remove “\(bookPendingRemoval?.title ?? "")” from the library?",
            isPresented: Binding(
                get: { bookPendingRemoval != nil },
                set: { if !$0 { bookPendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                guard let book = bookPendingRemoval else { return }
                if playbackStore.currentBookID == book.id {
                    playbackStore.unload()
                }
                libraryStore.removeBook(id: book.id)
                bookPendingRemoval = nil
            }
            Button("Cancel", role: .cancel) { bookPendingRemoval = nil }
        } message: {
            Text("Its audio is deleted. The original book file stays where it is.")
        }
        .alert("Import", isPresented: Binding(
            get: { libraryStore.importError != nil },
            set: { if !$0 { libraryStore.importError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(libraryStore.importError ?? "Unknown import error")
        }
        .alert("Voicing failed", isPresented: Binding(
            get: { libraryStore.conversionError != nil },
            set: { if !$0 { libraryStore.conversionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(libraryStore.conversionError ?? "Unknown voicing error")
        }
        .alert("Playback", isPresented: Binding(
            get: { playbackStore.playbackError != nil },
            set: { if !$0 { playbackStore.playbackError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(playbackStore.playbackError ?? "Unknown playback error")
        }
        .alert("Library storage failed", isPresented: Binding(
            get: { libraryStore.persistenceError != nil },
            set: { if !$0 { libraryStore.persistenceError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(libraryStore.persistenceError ?? "Unknown storage error")
        }
        .task {
            let remembered = UUID(uuidString: openBookIDString)
            await libraryStore.loadPersistedLibraryIfNeeded()
            if screen == .library, let remembered { screen = .book(remembered) }
            isSearchFocused = false // the window gives it the keyboard on opening, and space is for playing
        }
        // Voicing again acts on the selected book: keep it the one on screen, also after a relaunch.
        .onChange(of: openBook?.id, initial: true) { _, id in
            if let id { libraryStore.selectedBookID = id }
        }
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case .voices:
            VoicingView(onOpen: open)
        case .stats:
            StatsView()
        case .library, .book:
            if let book = openBook {
                BookView(
                    book: book,
                    art: art?.source == book.artSource ? art : nil,
                    onBack: { screen = .library },
                    onDeleteAudio: { bookPendingAudioDeletion = book },
                    onRemove: { bookPendingRemoval = book }
                )
                .id(book.id)
            } else {
                LibraryView(
                    query: query, heroBook: heroBook, art: art,
                    onOpen: open, onPlay: playOrPause,
                    onImport: { isImporterPresented = true },
                    onDeleteAudio: { bookPendingAudioDeletion = $0 },
                    onRemove: { bookPendingRemoval = $0 }
                )
            }
        }
    }

    // MARK: Which book

    /// What the player holds, else the book listened to last that still can be.
    private var listeningBook: Book? {
        libraryStore.books.first { $0.id == playbackStore.currentBookID }
            ?? libraryStore.startedBooks.first { $0.resumeChapter != nil }
    }

    private var heroBook: Book? { listeningBook ?? libraryStore.books.first }

    private var themeBook: Book? { openBook ?? heroBook }

    private var palette: BookPalette { art?.palette ?? .neutral }

    // MARK: Moving around

    private var place: TopBar.Place {
        switch screen {
        case .voices: .voices
        case .stats: .stats
        case .library: .library
        case .book: openBook != nil && openBook?.id == listeningBook?.id ? .reading : .library
        }
    }

    private func go(_ place: TopBar.Place) {
        switch place {
        case .library: screen = .library
        case .reading: if let listeningBook { open(listeningBook) }
        case .voices: screen = .voices
        case .stats: screen = .stats
        }
    }

    private func open(_ book: Book) {
        libraryStore.selectedBookID = book.id // voicing again acts on the selected book
        screen = .book(book.id)
    }

    /// The play button on a cover: plays and shows the page, or pauses where you are.
    private func playOrPause(_ book: Book) {
        if playbackStore.hasLoadedChapter(for: book.id) {
            playbackStore.togglePlayPause()
            if playbackStore.isPlaying { open(book) }
        } else {
            open(book)
            guard let chapter = book.resumeChapter else { return }
            playbackStore.play(bookID: book.id, chapter: chapter, speed: conversionStore.speed)
        }
    }

    // One freshly imported book opens straight away: the next step is always to voice it.
    // Several land in the library and leave the screen as it is.
    private func importBooks(from urls: [URL]) {
        Task {
            var failures: [String] = []
            var added = false
            for url in urls {
                added = await libraryStore.importBook(from: url)
                if let error = libraryStore.importError {
                    failures.append("\(url.lastPathComponent): \(error)")
                }
                // Importing selects the new book; in a batch, hand the selection straight back
                // to the book on screen so voicing again never aims at a different one mid-import.
                if urls.count > 1, let openBook {
                    libraryStore.selectedBookID = openBook.id
                }
            }
            if urls.count == 1, added, let id = libraryStore.selectedBookID {
                screen = .book(id)
            }
            if !failures.isEmpty {
                libraryStore.importError = failures.joined(separator: "\n")
            }
        }
    }
}

/// Asks before a book's audio goes: it is deleted for good.
private struct DeleteAudioDialog: ViewModifier {
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(PlaybackStore.self) private var playbackStore
    @Binding var book: Book?

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Delete the audio of “\(book?.title ?? "")”?",
            isPresented: Binding(get: { book != nil }, set: { if !$0 { book = nil } }),
            titleVisibility: .visible,
            presenting: book
        ) { book in
            Button("Delete Audio", role: .destructive) {
                if playbackStore.currentBookID == book.id {
                    playbackStore.unload()
                }
                libraryStore.deleteAudio(bookID: book.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: { book in
            Text("Frees \(libraryStore.audioSize(book).formatted(.byteCount(style: .file))). The book stays in the library. To listen again, it has to be voiced again.")
        }
    }
}

extension FocusedValues {
    /// Whether the window in front shows its file picker, for File ▸ Add Book.
    @Entry var isAddingBook: Binding<Bool>?
}
