import SwiftUI

// One window: the library, or one open book filling it. Each screen carries its own player.
struct ContentView: View {
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(PlaybackStore.self) private var playbackStore
    @State private var isImporterPresented = false
    // Remembered across launches: the app reopens on the book you were listening to.
    @AppStorage("library.openBookID") private var openBookIDString = ""
    @State private var bookPendingRemoval: Book?
    @State private var showsVoicing = false

    private var openBookID: Book.ID? {
        get { UUID(uuidString: openBookIDString) }
        nonmutating set { openBookIDString = newValue?.uuidString ?? "" }
    }

    private var openBook: Book? {
        libraryStore.books.first { $0.id == openBookID }
    }

    var body: some View {
        Group {
            if showsVoicing {
                VoicingView(
                    onLibrary: { showsVoicing = false; openBookID = nil },
                    onReading: readingBook.map { book in { open(book) } },
                    onImport: { isImporterPresented = true }
                )
            } else if let book = openBook {
                BookView(
                    book: book,
                    onBack: { openBookID = nil },
                    onRemove: { bookPendingRemoval = book },
                    onVoicing: { showsVoicing = true }
                )
            } else {
                LibraryView(
                    onOpen: open,
                    onImport: { isImporterPresented = true },
                    onRemove: { bookPendingRemoval = $0 },
                    onVoicing: { showsVoicing = true }
                )
            }
        }
        .animation(.smooth(duration: 0.25), value: openBookIDString)
        .animation(.smooth(duration: 0.25), value: showsVoicing)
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
        .alert("Conversion failed", isPresented: Binding(
            get: { libraryStore.conversionError != nil },
            set: { if !$0 { libraryStore.conversionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(libraryStore.conversionError ?? "Unknown conversion error")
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
            await libraryStore.loadPersistedLibraryIfNeeded()
        }
        // Convert / regenerate act on the selected book: keep it the one on screen, also after a relaunch.
        .onChange(of: openBook?.id, initial: true) { _, id in
            if let id { libraryStore.selectedBookID = id }
        }
    }

    private func open(_ book: Book) {
        libraryStore.selectedBookID = book.id // convert / regenerate act on the selected book
        openBookID = book.id
        showsVoicing = false
    }

    /// Where [reading] leads from the voicing screen: the open book, else the one in the player.
    private var readingBook: Book? {
        openBook ?? libraryStore.books.first { $0.id == playbackStore.currentBookID }
    }

    // One freshly imported book opens straight away: the next step is always "convert it".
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
                // to the book on screen so Convert never aims at a different one mid-import.
                if urls.count > 1, let openBookID {
                    libraryStore.selectedBookID = openBookID
                }
            }
            if urls.count == 1, added {
                openBookID = libraryStore.selectedBookID
                showsVoicing = false
            }
            if !failures.isEmpty {
                libraryStore.importError = failures.joined(separator: "\n")
            }
        }
    }
}
