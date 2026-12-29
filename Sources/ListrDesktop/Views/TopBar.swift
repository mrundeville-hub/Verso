import SwiftUI

/// The line of the window buttons: where you can go, what is being voiced, search, add a book.
struct TopBar: View {
    enum Place: String, CaseIterable {
        case library = "Library", reading = "Reading", voices = "Voices", stats = "Stats"

        var key: KeyEquivalent {
            switch self {
            case .library: "1"
            case .reading: "2"
            case .voices: "3"
            case .stats: "4"
            }
        }
    }

    static let height: CGFloat = 52

    @Environment(LibraryStore.self) private var libraryStore
    @Environment(\.palette) private var palette

    let current: Place
    /// False until some book can be listened to.
    let canRead: Bool
    /// The navigation lies on a cover: it needs a ground of its own.
    let isOverCover: Bool
    @Binding var query: String
    let isSearchFocused: FocusState<Bool>.Binding
    let onGo: (Place) -> Void
    let onImport: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(searchWidth: 190, isRoomy: true)
            row(searchWidth: 120, isRoomy: false)
        }
        .frame(height: Self.height)
        .background(TallTitleBar())
    }

    private func row(searchWidth: CGFloat, isRoomy: Bool) -> some View {
        HStack(spacing: 8) {
            navigation
            Spacer(minLength: 12)
            if let book = libraryStore.books.first(where: { $0.id == libraryStore.convertingBookID }) {
                voicing(book, isRoomy: isRoomy)
            }
            search.frame(width: searchWidth)
            Button(action: onImport) {
                Label("Add book", systemImage: "plus")
                    .labelStyle(BarLabelStyle(showsTitle: isRoomy))
            }
            .buttonStyle(.listrSecondary)
            .disabled(libraryStore.isImporting)
            .help("Add an FB2, EPUB or TXT book  ⌘O")
            .accessibilityLabel("Add book")
        }
        .padding(.leading, 84) // the window buttons
        .padding(.trailing, 14)
    }

    private var navigation: some View {
        HStack(spacing: 2) {
            ForEach(Place.allCases, id: \.self) { place in
                Button(place.rawValue) { onGo(place) }
                    .buttonStyle(.listrQuiet(isCurrent: place == current))
                    .keyboardShortcut(place.key)
                    .disabled(place == .reading && !canRead)
                    .help(place == .reading && !canRead ? "Nothing to listen to yet" : place.rawValue)
                    .accessibilityAddTraits(place == current ? .isSelected : [])
            }
        }
        .fixedSize()
        .padding(2)
        .background {
            if isOverCover {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.ground.opacity(0.86))
            }
        }
    }

    private func voicing(_ book: Book, isRoomy: Bool) -> some View {
        let done = libraryStore.voicedCount(book), total = book.chapters.count
        return Button { onGo(.voices) } label: {
            HStack(spacing: 7) {
                Circle()
                    .stroke(palette.text.opacity(0.18), lineWidth: 2)
                    .overlay {
                        Circle()
                            .trim(from: 0, to: Double(done) / Double(max(total, 1)))
                            .stroke(palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 13, height: 13)
                Text(isRoomy ? "Voicing \(done) of \(total)" : "\(done)/\(total)").monospacedDigit()
            }
        }
        .buttonStyle(.listrQuiet())
        .fixedSize()
        .help("“\(book.title)” is being voiced")
        .accessibilityLabel("Voicing \(book.title), \(done) of \(total) chapters")
    }

    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
            TextField("Search", text: $query, prompt: Text("Search").foregroundStyle(palette.secondary))
                .textFieldStyle(.plain)
                .foregroundStyle(palette.text)
                .focused(isSearchFocused)
                .onExitCommand { query = ""; isSearchFocused.wrappedValue = false }
            if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(palette.secondary)
            }
        }
        .font(.listr(13))
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(palette.ground.opacity(0.7), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isSearchFocused.wrappedValue ? palette.secondary : palette.rule)
        }
        .help("Search by title or author  ⌘F")
    }
}

private struct BarLabelStyle: LabelStyle {
    let showsTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 11, weight: .medium))
            if showsTitle { configuration.title }
        }
    }
}

// An empty toolbar makes the title bar as tall as this bar, which centres the window buttons on it.
private struct TallTitleBar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar == nil else { return }
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
        }
    }
}
