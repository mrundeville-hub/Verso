import SwiftUI

/// Home: the book to go on with behind the glass, then the shelf.
struct LibraryView: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.palette) private var palette

    let query: String
    /// The book at the top: the one listened to last, else the one added last.
    let heroBook: Book?
    let art: BookArt?
    let onOpen: (Book) -> Void
    let onPlay: (Book) -> Void
    let onImport: () -> Void
    let onDeleteAudio: (Book) -> Void
    let onRemove: (Book) -> Void

    @AppStorage("library.sort") private var sort = Sort.recent
    @AppStorage("library.layout") private var layout = Layout.grid
    @State private var filter = ShelfFilter.all
    @State private var isConfirmingVoiceAll = false

    private enum Layout: String {
        case grid, coverFlow // the values saved by earlier versions
    }

    private enum Sort: String, CaseIterable {
        case recent = "Recently added"
        case title = "Title"
        case author = "Author"
    }

    var body: some View {
        Group {
            if libraryStore.isLoading {
                Text("Opening the library…")
                    .font(.listr(14))
                    .foregroundStyle(palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if libraryStore.books.isEmpty {
                empty
            } else if layout == .coverFlow {
                VStack(spacing: 0) {
                    shelfBar.padding(.top, TopBar.height)
                    if visibleBooks.isEmpty { nothingFound } else { CoverFlowView(books: visibleBooks, onOpen: onOpen) }
                }
            } else {
                grid
            }
        }
        .confirmationDialog(
            "Voice \(unvoicedBooks.count) books?",
            isPresented: $isConfirmingVoiceAll,
            titleVisibility: .visible
        ) {
            Button("Voice") { voice(unvoicedBooks) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They are voiced one after another with the voice chosen in Voices. You can listen to finished chapters meanwhile, and stop at any time.")
        }
    }

    // MARK: Shelf

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let heroBook, query.isEmpty {
                    LibraryHero(
                        book: heroBook,
                        art: art?.source == heroBook.artSource ? art : nil,
                        onOpen: { onOpen(heroBook) }, onPlay: { onPlay(heroBook) }, onVoice: { voice([heroBook]) }
                    )
                } else {
                    Color.clear.frame(height: TopBar.height)
                }
                shelfBar
                if visibleBooks.isEmpty {
                    nothingFound.padding(.top, 40)
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 124, maximum: 180), spacing: 20, alignment: .top)],
                        alignment: .leading,
                        spacing: 24
                    ) {
                        ForEach(visibleBooks) { book in
                            BookCell(
                                book: book,
                                isPlaying: playbackStore.currentBookID == book.id && playbackStore.isPlaying,
                                onOpen: { onOpen(book) }, onPlay: { onPlay(book) }, onVoice: { voice([book]) }
                            )
                            .contextMenu { menu(book) }
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
        }
        .modifier(GroundUnderTopBar())
    }

    private var shelfBar: some View {
        HStack(spacing: 2) {
            ForEach(ShelfFilter.allCases, id: \.self) { option in
                Button { filter = option } label: {
                    HStack(spacing: 5) {
                        Text(option.rawValue)
                        Text("\(count(option))").monospacedDigit().foregroundStyle(palette.faint)
                    }
                }
                .buttonStyle(.listrQuiet(isCurrent: filter == option))
                .accessibilityAddTraits(filter == option ? .isSelected : [])
            }
            if filter == .unvoiced, unvoicedBooks.count > 1 {
                Button("Voice all…") { isConfirmingVoiceAll = true }
                    .buttonStyle(.listrSecondary)
                    .padding(.leading, 8)
                    .help("Add every book shown here to the voicing queue")
            }
            Spacer(minLength: 12)
            Menu {
                Picker("Sort by", selection: $sort) {
                    ForEach(Sort.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.inline)
                Picker("View", selection: $layout) {
                    Text("Covers").tag(Layout.grid)
                    Text("Cover Flow").tag(Layout.coverFlow)
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Text(sort.rawValue)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.listrQuiet())
            .help("Order and view")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 18) // the words, not their hover grounds, line up with the covers
        .padding(.vertical, 8)
    }

    @ViewBuilder private func menu(_ book: Book) -> some View {
        Button("Open") { onOpen(book) }
        Button("Voice") { voice([book]) }
            .disabled(!libraryStore.canConvert(book))
        Divider()
        if libraryStore.canDeleteAudio(book) {
            Button("Delete Audio…", role: .destructive) { onDeleteAudio(book) }
        }
        Button("Remove from Library…", role: .destructive) { onRemove(book) }
    }

    private var nothingFound: some View {
        Text(query.isEmpty ? "No books here yet." : "Nothing on the shelf matches “\(query)”.")
            .font(.listr(14))
            .foregroundStyle(palette.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Text("Add your first book")
                .font(.listr(34, .bold))
                .tracking(-1)
                .foregroundStyle(palette.text)
            Text("Drop an FB2, EPUB or TXT file here, and Verso turns it into an audiobook.")
                .font(.listr(14))
                .foregroundStyle(palette.secondary)
            Button("Choose a file…", action: onImport)
                .buttonStyle(.listrPrimaryLarge)
                .disabled(libraryStore.isImporting)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Filter, search and sort

    private var foundBooks: [Book] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return libraryStore.books }
        return libraryStore.books.filter {
            $0.title.localizedStandardContains(text) || $0.author.localizedStandardContains(text)
        }
    }

    private func count(_ filter: ShelfFilter) -> Int {
        foundBooks.count { filter.matches(libraryStore.stage(of: $0)) }
    }

    private var visibleBooks: [Book] {
        let found = foundBooks.filter { filter.matches(libraryStore.stage(of: $0)) }
        func ascending(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        switch sort {
        case .recent: return found // the library keeps the newest book first
        case .title: return found.sorted { ascending($0.title, $1.title) }
        case .author: return found.sorted { $0.author == $1.author ? ascending($0.title, $1.title) : ascending($0.author, $1.author) }
        }
    }

    private var unvoicedBooks: [Book] {
        visibleBooks.filter { libraryStore.stage(of: $0) == .unvoiced && libraryStore.canConvert($0) }
    }

    private func voice(_ books: [Book]) {
        libraryStore.convert(bookIDs: books.map(\.id), configuration: conversionStore.activeConfiguration)
    }
}

/// Covers pass under the top bar without running into its words. The state is kept here, so that
/// the first turn of the wheel does not work the whole shelf out again.
private struct GroundUnderTopBar: ViewModifier {
    @Environment(\.palette) private var palette
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 8 } action: { _, now in isScrolled = now }
            .overlay(alignment: .top) {
                palette.ground.opacity(0.94)
                    .overlay(alignment: .bottom) { palette.rule.frame(height: 1) }
                    .frame(height: TopBar.height)
                    .opacity(isScrolled ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: isScrolled)
                    .allowsHitTesting(false)
            }
    }
}

// The cover stretched wide behind ribbed glass, the title over it and one button.
private struct LibraryHero: View {
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.palette) private var palette

    let book: Book
    let art: BookArt?
    let onOpen: () -> Void
    let onPlay: () -> Void
    let onVoice: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Text(book.title)
                    .font(.listr(56, .bold))
                    .tracking(-1.6)
                    .lineSpacing(-6)
                    .foregroundStyle(palette.text)
                    .lineLimit(3)
                    .minimumScaleFactor(0.5)
                    .fixedSize(horizontal: false, vertical: false)
                    .frame(maxWidth: 620, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Text(book.author).font(.listr(16)).foregroundStyle(palette.secondary).lineLimit(1)
                HStack(spacing: 14) {
                    action
                    Text(caption).font(.listr(12)).lineSpacing(2).foregroundStyle(palette.secondary).lineLimit(2)
                }
                .padding(.top, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onOpen) {
                ListrCover(seed: book.title, imagePath: book.coverPath)
                    .frame(width: 236 * CoverImages.aspectRatio(seed: book.title, path: book.coverPath), height: 236)
                    .shadow(color: .black.opacity(0.45), radius: 22, y: 14)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 40)
            .help("Open “\(book.title)”")
            .accessibilityLabel("Open \(book.title)")
        }
        .padding(.horizontal, 28)
        .padding(.top, TopBar.height)
        .padding(.bottom, 28)
        .frame(height: 336)
        .background { background }
        .clipped()
    }

    @ViewBuilder private var action: some View {
        if isPlaying {
            Button { playbackStore.togglePlayPause() } label: { Label("Pause", systemImage: "pause.fill") }
                .buttonStyle(.listrPrimaryLarge)
        } else if book.resumeChapter != nil {
            Button(action: onPlay) { Label(book.timeLeft == nil ? "Listen" : "Resume", systemImage: "play.fill") }
                .buttonStyle(.listrPrimaryLarge)
        } else if libraryStore.canConvert(book) {
            Button("Voice this book", action: onVoice).buttonStyle(.listrPrimaryLarge)
        } else {
            Button("Open", action: onOpen).buttonStyle(.listrPrimaryLarge)
        }
    }

    private var isPlaying: Bool { playbackStore.hasLoadedChapter(for: book.id) && playbackStore.isPlaying }

    private var caption: String {
        guard let chapter = book.resumeChapter else {
            let status = libraryStore.statusLine(book)
            return status.isEmpty ? "\(book.chapters.count) chapters" : status
        }
        return "\(chapter.label)\n\(libraryStore.statusLine(book))"
    }

    private var background: some View {
        GeometryReader { geo in
            ZStack(alignment: .trailing) {
                if let art {
                    Image(decorative: art.hero, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: max(geo.size.width * 0.78, geo.size.height * 3.2), height: geo.size.height)
                        .clipped()
                        .transition(.opacity)
                }
                LinearGradient(stops: [
                    .init(color: palette.ground, location: 0.34),
                    .init(color: palette.ground.opacity(0.76), location: 0.5),
                    .init(color: palette.ground.opacity(0), location: 0.78)
                ], startPoint: .leading, endPoint: .trailing)
                VStack(spacing: 0) {
                    LinearGradient(colors: [palette.ground, palette.ground.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 104)
                    Spacer(minLength: 0)
                    LinearGradient(colors: [palette.ground.opacity(0), palette.ground], startPoint: .top, endPoint: .bottom).frame(height: 56)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
        }
        .animation(.easeOut(duration: 0.3), value: art?.source)
        .accessibilityHidden(true)
    }
}

// A cover with its title, author and what can be done with it.
private struct BookCell: View {
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(\.palette) private var palette

    let book: Book
    let isPlaying: Bool
    let onOpen: () -> Void
    let onPlay: () -> Void
    let onVoice: () -> Void

    @State private var isHovered = false

    var body: some View {
        let status = isPlaying ? "Playing" : libraryStore.statusLine(book)
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 9) {
                ListrCover(seed: book.title, imagePath: book.coverPath)
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .background {
                        // Cast by a plain shape: a shadow worked out from the picture is redrawn as it moves.
                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.black).shadow(color: .black.opacity(0.4), radius: 7, y: 5)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.listr(13, .medium)).foregroundStyle(palette.text)
                    Text(book.author).font(.listr(12)).foregroundStyle(palette.secondary)
                    if !status.isEmpty {
                        Text(status).font(.listr(12)).monospacedDigit().foregroundStyle(isLive ? palette.accent : palette.secondary)
                    }
                }
                .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(book.title)
        .accessibilityLabel([book.title, book.author, status].filter { !$0.isEmpty }.joined(separator: ", "))
        // On the cover, not in it: a button inside a button never gets the click.
        .overlay(alignment: .top) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .bottomTrailing) { badge.padding(8) }
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }

    private var isLive: Bool {
        if case .voicing = libraryStore.stage(of: book) { return true }
        return isPlaying
    }

    @ViewBuilder private var badge: some View {
        if book.chapters.contains(where: { $0.status == .ready }) {
            Button(action: onPlay) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12))
                    .offset(x: isPlaying ? 0 : 1)
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.95), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(CoverBadgeStyle())
            .accessibilityLabel("\(isPlaying ? "Pause" : "Play") \(book.title)")
        } else if isHovered, libraryStore.canConvert(book) {
            Button(action: onVoice) {
                Text("Voice")
                    .font(.listr(13, .medium))
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(CoverBadgeStyle())
            .transition(.opacity)
            .accessibilityLabel("Voice \(book.title)")
        }
    }
}

/// White on any cover.
private struct CoverBadgeStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.black)
            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

extension Book {
    var artSource: BookArt.Source { BookArt.Source(title: title, coverPath: coverPath) }
}
