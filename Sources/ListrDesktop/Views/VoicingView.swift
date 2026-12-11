import SwiftUI

// Choosing a voice by ear, and the queue of books being voiced. Voices are giant bracketed
// names grouped by engine; [PREVIEW] picks one and reads a sample sentence with it.
struct VoicingView: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore

    let onLibrary: () -> Void
    let onReading: (() -> Void)?
    let onImport: () -> Void

    @State private var preview = VoicePreviewService()

    var body: some View {
        BracketPage {
            notes
        } main: {
            main
        } side: {
            queue
        }
        .navigationTitle("Voicing")
    }

    // MARK: Left

    private var notes: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Verso")
            Text("Pick a voice by ear.\nIt reads every chapter voiced from now on; finished chapters keep the voice they have.")
            Text("Click a [name] to choose it.\n[PREVIEW] reads one sentence with it.")
                .foregroundStyle(ListrTheme.secondary)

            Spacer(minLength: 24)

            HairlineRule().frame(width: 230)
            Button(action: onImport) {
                Text("Add a book…").underline()
            }
            .buttonStyle(.plain)
            .disabled(libraryStore.isImporting)
            Text("Voice folders and command lines\nlive in [Preferences].")
                .foregroundStyle(ListrTheme.secondary)
        }
        .font(.listr(14))
        .foregroundStyle(ListrTheme.text)
        .padding(.top, 36)
    }

    // MARK: Middle: the voices

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            BracketNav(current: .voicing, onLibrary: onLibrary, onReading: onReading, onVoicing: {}) {
                EmptyView()
            }

            HStack {
                Text("VOICE").foregroundStyle(ListrTheme.secondary)
                Spacer()
                Text(conversionStore.isSelectedEngineReady ? "READY" : "NEEDS SETUP IN [PREFERENCES]")
                    .foregroundStyle(conversionStore.isSelectedEngineReady ? ListrTheme.secondary : .red)
            }
            .font(.listr(11))
            .padding(.top, 34)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(families, id: \.self) { family in
                        Text(family.uppercased())
                            .font(.listr(11))
                            .foregroundStyle(ListrTheme.secondary)
                            .padding(.top, 22)
                            .padding(.bottom, 2)
                        ForEach(conversionStore.voiceOptions.filter { $0.family == family }) { option in
                            VoiceRow(
                                option: option,
                                isSelected: option.choice == conversionStore.voiceChoice,
                                isPreviewing: preview.isRunning && option.choice == conversionStore.voiceChoice,
                                onSelect: { conversionStore.select(option.choice) },
                                onPreview: {
                                    conversionStore.select(option.choice)
                                    Task { await preview.play(configuration: conversionStore.activeConfiguration) }
                                }
                            )
                            .disabled(preview.isRunning)
                        }
                    }
                }
            }
            .scrollIndicators(.never)

            if let error = preview.errorMessage {
                Text(error)
                    .font(.listr(11))
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .padding(.top, 8)
            }
        }
    }

    private var families: [String] {
        conversionStore.voiceOptions.reduce(into: []) { if !$0.contains($1.family) { $0.append($1.family) } }
    }

    // MARK: Right: the queue

    private var queue: some View {
        VStack(alignment: .leading, spacing: 0) {
            BracketHeading(title: "Now voicing")
                .padding(.top, 36)

            if let book = libraryStore.books.first(where: { $0.id == libraryStore.convertingBookID }) {
                NowVoicing(book: book)
                    .padding(.top, 18)
            } else {
                Text("Nothing is being voiced.\nOpen a book and choose [convert to audio].")
                    .font(.listr(14))
                    .foregroundStyle(ListrTheme.secondary)
                    .padding(.top, 12)
            }

            HairlineRule().padding(.vertical, 28)

            BracketHeading(title: "Waiting")
            let waiting = libraryStore.conversionQueue.compactMap { id in libraryStore.books.first { $0.id == id } }
            if waiting.isEmpty {
                Text("The queue is empty.")
                    .font(.listr(14))
                    .foregroundStyle(ListrTheme.secondary)
                    .padding(.top, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(waiting) { book in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(book.title).foregroundStyle(ListrTheme.text)
                                Text(book.author).foregroundStyle(ListrTheme.secondary)
                            }
                            .font(.listr(14))
                        }
                    }
                }
                .scrollIndicators(.never)
                .padding(.top, 12)
            }

            Spacer(minLength: 20)
            PreferencesLink()
        }
    }
}

private struct VoiceRow: View {
    let option: VoiceOption
    let isSelected: Bool
    let isPreviewing: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            Button(action: onSelect) {
                Text("[\(option.name.lowercased())]")
                    .font(.listr(56))
                    .foregroundStyle(isSelected || isHovered ? ListrTheme.text : ListrTheme.faint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .accessibilityLabel(option.name)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Spacer(minLength: 0)

            Button(isPreviewing ? "PREPARING…" : "PREVIEW", action: onPreview)
                .buttonStyle(BracketButtonStyle(size: 11, isCurrent: isPreviewing))
                .fixedSize()
        }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

// The book being voiced: its cover, which chapter, a bar, and [STOP].
private struct NowVoicing: View {
    @Environment(LibraryStore.self) private var libraryStore

    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                ListrCover(seed: book.title, imagePath: book.coverPath, cornerRadius: 0)
                    .frame(width: 124, height: 166)
                VStack(alignment: .leading, spacing: 4) {
                    if let chapter = book.chapters.first(where: { $0.status == .converting }) {
                        Text(chapter.title).lineLimit(2)
                    }
                    Text("\(ready) of \(book.chapters.count) chapters").monospacedDigit()
                    Spacer()
                    Button("STOP") { libraryStore.cancelConversion() }
                        .buttonStyle(BracketButtonStyle(size: 11, isCurrent: true))
                        .help("Stop voicing and clear the queue. Finished chapters are kept.")
                }
                .font(.listr(11))
                .foregroundStyle(ListrTheme.secondary)
                .frame(height: 166)
            }
            Text(book.title)
                .font(.listr(14))
                .foregroundStyle(ListrTheme.text)
                .padding(.top, 12)
            Text(book.author)
                .font(.listr(14))
                .foregroundStyle(ListrTheme.secondary)
            LineSlider(value: .constant(book.progress), showsKnob: false)
                .disabled(true)
                .padding(.top, 12)
            Text("You can listen to finished chapters meanwhile.")
                .font(.listr(11))
                .foregroundStyle(ListrTheme.secondary)
        }
    }

    private var ready: Int { book.chapters.filter { $0.status == .ready }.count }
}
