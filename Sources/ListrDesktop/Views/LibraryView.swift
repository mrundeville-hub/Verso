import SwiftUI

// Home screen in the brackets language: the shelf as giant bracketed titles (or covers, or
// Cover Flow), notes on the left, and on the right the book to carry on with and five weeks
// of listening.
struct LibraryView: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(PlaybackStore.self) private var playbackStore

    let onOpen: (Book) -> Void
    let onImport: () -> Void
    let onRemove: (Book) -> Void
    let onVoicing: () -> Void

    @State private var query = ""
    @AppStorage("library.sort") private var sort = Sort.recent
    @AppStorage("library.layout") private var layout = Layout.titles
    @FocusState private var isSearchFocused: Bool
    @State private var isConfirmingConvertAll = false

    private enum Layout: String, CaseIterable {
        case titles, grid, coverFlow // "grid" and "coverFlow" are the values saved by earlier versions

        var label: String {
            switch self {
            case .titles: "TITLES"
            case .grid: "COVERS"
            case .coverFlow: "COVER FLOW"
            }
        }
    }

    var body: some View {
        BracketPage {
            notes
        } main: {
            main
        } side: {
            sidebar
        }
        .navigationTitle("Library")
        .background {
            // ⌘F jumps to the search line.
            Button("Search") { isSearchFocused = true }
                .keyboardShortcut("f")
                .opacity(0) // not .hidden(): a hidden button does not receive its shortcut
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .confirmationDialog(
            "Convert \(convertibleBooks.count) books to audio?",
            isPresented: $isConfirmingConvertAll,
            titleVisibility: .visible
        ) {
            Button("Convert") { convert(convertibleBooks) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They are converted one after another with the voice chosen in Settings. You can listen to finished chapters meanwhile, and stop at any time.")
        }
    }

    // MARK: Left: notes and adding a book

    private var notes: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Verso")
            Text(shelfSummary)
            Text("Click any [title] to open the book.\nDrop a file anywhere to add one.\nType to search, [esc] to clear.")
                .foregroundStyle(ListrTheme.secondary)

            Spacer(minLength: 24)

            HairlineRule().frame(width: 230)
            Button(action: onImport) {
                Text("Add a book…").underline()
            }
            .buttonStyle(.plain)
            .disabled(libraryStore.isImporting)
            Text("FB2\nEPUB\nTXT")
                .foregroundStyle(ListrTheme.secondary)
        }
        .font(.listr(14))
        .foregroundStyle(ListrTheme.text)
        .padding(.top, 36)
    }

    private var shelfSummary: String {
        let count = libraryStore.books.count
        let voicing = libraryStore.books.filter { $0.status == .converting || libraryStore.conversionQueue.contains($0.id) }.count
        let books = count == 1 ? "One book lives" : "\(count) books live"
        guard voicing > 0 else { return "\(books) on this Mac." }
        return "\(books) on this Mac.\n" + (voicing == 1 ? "One is still being voiced." : "\(voicing) are still being voiced.")
    }

    // MARK: Middle: the shelf

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            BracketNav(current: .library, onLibrary: {}, onReading: continueBook.map { book in { onOpen(book) } }, onVoicing: onVoicing) {
                queueStatus
            }

            controls
                .padding(.top, 34)

            TextField("Type to search", text: $query)
                .textFieldStyle(.plain)
                .font(.listr(14))
                .foregroundStyle(ListrTheme.text)
                .focused($isSearchFocused)
                .onExitCommand { query = ""; isSearchFocused = false }
                .padding(.top, 14)

            shelf
                .padding(.top, 18)
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button {
                let all = Sort.allCases
                sort = all[(all.firstIndex(of: sort)! + 1) % all.count]
            } label: {
                Text("SORTED BY ").foregroundStyle(ListrTheme.secondary)
                    + Text("[\(sort.rawValue.uppercased())]").foregroundStyle(ListrTheme.text)
            }
            .help("Change the order")
            Spacer()
            HStack(spacing: 8) {
                Text("VIEW").foregroundStyle(ListrTheme.secondary)
                ForEach(Layout.allCases, id: \.self) { option in
                    Button(option == layout ? "[\(option.label)]" : option.label) { layout = option }
                        .foregroundStyle(option == layout ? ListrTheme.text : ListrTheme.secondary)
                }
            }
            Spacer()
            Text(visibleBooks.count == 1 ? "1 BOOK" : "\(visibleBooks.count) BOOKS")
                .foregroundStyle(ListrTheme.secondary)
        }
        .buttonStyle(.plain)
        .font(.listr(11))
    }

    // Conversion queue in the nav row: what is being voiced, [stop], or [convert N books].
    @ViewBuilder private var queueStatus: some View {
        if let converting = libraryStore.books.first(where: { $0.id == libraryStore.convertingBookID }) {
            HStack(spacing: 10) {
                Text(queueLabel(converting))
                    .foregroundStyle(ListrTheme.text)
                    .lineLimit(1)
                Button("stop") { libraryStore.cancelConversion() }
                    .help("Stop voicing and clear the queue. Finished chapters are kept.")
            }
        } else if !convertibleBooks.isEmpty {
            Button(convertibleBooks.count == 1 ? "voice 1 book" : "voice \(convertibleBooks.count) books") {
                if convertibleBooks.count == 1 { convert(convertibleBooks) } else { isConfirmingConvertAll = true }
            }
            .help("Add every book shown here to the voicing queue")
        }
    }

    private func queueLabel(_ converting: Book) -> String {
        let waiting = libraryStore.conversionQueue.count
        let title = converting.title.count > 24 ? converting.title.prefix(23) + "…" : converting.title
        return "voicing “\(title)”" + (waiting > 0 ? ", \(waiting) waiting" : "")
    }

    @ViewBuilder private var shelf: some View {
        if libraryStore.isLoading {
            Text("Opening the library…")
                .font(.listr(14))
                .foregroundStyle(ListrTheme.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if libraryStore.books.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Button("add a book", action: onImport)
                    .buttonStyle(BracketButtonStyle(size: 72, restColor: ListrTheme.faint))
                    .disabled(libraryStore.isImporting)
                Text("Drop an FB2, EPUB or TXT file here and Verso turns it into an audiobook.")
                    .font(.listr(14))
                    .foregroundStyle(ListrTheme.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if visibleBooks.isEmpty {
            Text("Nothing on the shelf matches “\(query)”.")
                .font(.listr(14))
                .foregroundStyle(ListrTheme.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            switch layout {
            case .titles: titles
            case .grid: covers
            case .coverFlow: CoverFlowView(books: visibleBooks, onOpen: onOpen)
            }
        }
    }

    private var titles: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(visibleBooks) { book in
                    TitleRow(book: book, isCurrent: playbackStore.currentBookID == book.id, detail: detail(book)) {
                        onOpen(book)
                    }
                    .contextMenu { menu(book) }
                }
            }
            .animation(.smooth(duration: 0.25), value: visibleBooks.map(\.id))
        }
        .scrollIndicators(.never)
    }

    private var covers: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 24, alignment: .top)],
                alignment: .leading,
                spacing: 28
            ) {
                ForEach(visibleBooks) { book in
                    BookCell(book: book, detail: detail(book)) { onOpen(book) }
                        .contextMenu { menu(book) }
                }
            }
            .animation(.smooth(duration: 0.25), value: visibleBooks.map(\.id))
        }
        .scrollIndicators(.never)
    }

    @ViewBuilder private func menu(_ book: Book) -> some View {
        Button("Convert to Audio") { convert([book]) }
            .disabled(!libraryStore.canConvert(book))
        Divider()
        Button("Remove from Library…", role: .destructive) { onRemove(book) }
    }

    // One quiet line: what you can do with this book right now.
    private func detail(_ book: Book) -> String {
        if playbackStore.currentBookID == book.id, playbackStore.isPlaying { return "playing" }
        if libraryStore.conversionQueue.contains(book.id) { return "waiting to be voiced" }
        return switch book.status {
        case .ready: book.duration > 0 ? book.durationLabel : "ready"
        case .converting: "voicing, \(Int(book.progress * 100))%"
        case .failed: "needs attention"
        case .queued: "\(Int(book.progress * 100))% voiced"
        case .imported: "not voiced yet"
        }
    }

    // MARK: Right: carry on, and five weeks of listening

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            BracketHeading(title: "Continue listening")
                .padding(.top, 36)
            if let book = continueBook {
                ContinueListening(book: book) { onOpen(book) }
                    .padding(.top, 18)
            } else {
                Text("Nothing started yet. Open a book and press [play].")
                    .font(.listr(14))
                    .foregroundStyle(ListrTheme.secondary)
                    .padding(.top, 12)
            }

            HairlineRule().padding(.vertical, 28)

            ListeningSummary()

            Spacer(minLength: 20)
            PreferencesLink()
        }
    }

    /// What is loaded, else the book listened to last: carrying on is one click away.
    private var continueBook: Book? {
        libraryStore.books.first { $0.id == playbackStore.currentBookID }
            ?? libraryStore.startedBooks.first { $0.resumeChapter != nil }
    }

    // MARK: Conversion queue, search and sort

    private var convertibleBooks: [Book] {
        visibleBooks.filter(libraryStore.canConvert)
    }

    private func convert(_ books: [Book]) {
        libraryStore.convert(bookIDs: books.map(\.id), configuration: conversionStore.activeConfiguration)
    }

    private enum Sort: String, CaseIterable {
        case recent = "Recently added"
        case title = "Title"
        case author = "Author"
    }

    private var visibleBooks: [Book] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let found = text.isEmpty ? libraryStore.books : libraryStore.books.filter {
            $0.title.localizedStandardContains(text) || $0.author.localizedStandardContains(text)
        }
        func ascending(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        switch sort {
        case .recent: return found // the library keeps the newest book first
        case .title: return found.sorted { ascending($0.title, $1.title) }
        case .author: return found.sorted { $0.author == $1.author ? ascending($0.title, $1.title) : ascending($0.author, $1.author) }
        }
    }
}

// `[анна каренина]` set large: faint until hovered, black for the book in the player.
private struct TitleRow: View {
    let book: Book
    let isCurrent: Bool
    let detail: String
    let open: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .center, spacing: 20) {
                Text("[\(book.title.lowercased())]")
                    .font(.listr(64))
                    .foregroundStyle(isCurrent || isHovered ? ListrTheme.text : ListrTheme.faint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(book.author).foregroundStyle(ListrTheme.text)
                    Text(detail).foregroundStyle(ListrTheme.secondary)
                }
                .font(.listr(11))
                .lineLimit(1)
                .fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .accessibilityLabel("\(book.title), \(book.author), \(detail)")
    }
}

// A plain rectangular cover with its title and author under it.
private struct BookCell: View {
    let book: Book
    let detail: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                ListrCover(seed: book.title, imagePath: book.coverPath, cornerRadius: 0)
                    .aspectRatio(3 / 4, contentMode: .fit)
                VStack(alignment: .leading, spacing: 1) {
                    Text(book.title).foregroundStyle(ListrTheme.text).lineLimit(2)
                    Text(book.author).foregroundStyle(ListrTheme.secondary).lineLimit(1)
                    Text(detail).font(.listr(11)).foregroundStyle(ListrTheme.secondary).lineLimit(1)
                }
                .font(.listr(14))
                .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(book.title), \(book.author), \(detail)")
    }
}

// The book to carry on with: its cover, where you stopped, and [RESUME] / [PAUSE].
private struct ContinueListening: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(PlaybackStore.self) private var playbackStore

    let book: Book
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Button(action: open) {
                    ListrCover(seed: book.title, imagePath: book.coverPath, cornerRadius: 0)
                        .frame(width: 124, height: 166)
                }
                .buttonStyle(.plain)
                .help("Open this book")

                VStack(alignment: .leading, spacing: 4) {
                    Text(chapterTitle).lineLimit(2)
                    Text(position).monospacedDigit()
                    Spacer()
                    Button(isLoaded && playbackStore.isPlaying ? "PAUSE" : "RESUME", action: playOrPause)
                        .buttonStyle(BracketButtonStyle(size: 11, isCurrent: true))
                        .disabled(!isLoaded && book.resumeChapter == nil)
                }
                .font(.listr(11))
                .foregroundStyle(ListrTheme.secondary)
                .frame(height: 166)
            }
            Button(action: open) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(book.title).foregroundStyle(ListrTheme.text)
                    Text(book.author).foregroundStyle(ListrTheme.secondary)
                }
                .font(.listr(14))
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
    }

    private var isLoaded: Bool { playbackStore.hasLoadedChapter(for: book.id) }

    private var chapterTitle: String {
        isLoaded ? playbackStore.currentTitle : (book.resumeChapter?.title ?? "")
    }

    private var position: String {
        if isLoaded { return "\(playbackStore.elapsed.listrTimecode) of \(playbackStore.duration.listrTimecode)" }
        guard let chapter = book.resumeChapter else { return "" }
        let number = (book.chapters.firstIndex { $0.id == chapter.id } ?? 0) + 1
        return "chapter \(number) of \(book.chapters.count)"
    }

    private func playOrPause() {
        if isLoaded {
            playbackStore.togglePlayPause()
        } else if let chapter = book.resumeChapter {
            playbackStore.play(bookID: book.id, chapter: chapter, speed: conversionStore.speed)
        }
    }
}

extension LibraryStore {
    /// Books listened to at least once, the most recent first.
    var startedBooks: [Book] {
        books
            .filter { $0.lastPlayedAt != nil || $0.chapters.contains { ($0.resumePosition ?? 0) > 0 } }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
    }
}
