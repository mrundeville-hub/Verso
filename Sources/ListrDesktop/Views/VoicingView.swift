import SwiftUI

/// Choosing a voice by ear, and the queue of books being voiced.
struct VoicingView: View {
    @Environment(ConversionStore.self) private var conversionStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(\.palette) private var palette

    let onOpen: (Book) -> Void

    @State private var preview = VoicePreviewService()
    @State private var isVoicesFolderLocked = false

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                HStack(alignment: .top, spacing: min(max(geo.size.width * 0.05, 24), 64)) {
                    voices.frame(maxWidth: 620, alignment: .leading)
                    queue.frame(width: min(max(geo.size.width * 0.3, 210), 300), alignment: .leading)
                }
                .padding(.horizontal, 28)
                .padding(.top, TopBar.height + 24)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { isVoicesFolderLocked = ConversionStore.lockedVoicesFolder() != nil }
    }

    // MARK: The voices

    private var voices: some View {
        let options = conversionStore.voiceOptions
        return VStack(alignment: .leading, spacing: 0) {
            Text("Voices")
                .font(.listr(34, .bold))
                .tracking(-1)
                .foregroundStyle(palette.text)
                .accessibilityAddTraits(.isHeader)
            Text("The chosen voice reads every chapter voiced from now on.")
                .font(.listr(14))
                .foregroundStyle(palette.secondary)
                .padding(.top, 8)
            if isVoicesFolderLocked {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your installed voices are missing here because macOS keeps Verso out of their folder. Allow it under Files and Folders, then open Verso again.")
                        .font(.listr(13))
                        .lineSpacing(3)
                        .foregroundStyle(palette.text)
                    Button("Open Files and Folders…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                    }
                    .buttonStyle(.listrSecondary)
                }
                .padding(14)
                .background(palette.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 16)
            }
            if let problem {
                Text(problem)
                    .font(.listr(13))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .padding(.top, 12)
            }
            group("On this Mac", options.filter { !$0.isOnline })
            group("Online", options.filter(\.isOnline))
            SettingsLink { Text("Voice settings…") }
                .buttonStyle(.listrSecondary)
                .padding(.top, 20)
        }
    }

    private var problem: String? {
        preview.errorMessage ?? (conversionStore.isSelectedEngineReady ? nil : "This voice is not set up yet. Finish it in Voice settings.")
    }

    @ViewBuilder private func group(_ title: String, _ options: [VoiceOption]) -> some View {
        if !options.isEmpty {
            SectionTitle(title).padding(.top, 26).padding(.bottom, 6)
            ForEach(options) { option in
                let isSelected = option.choice == conversionStore.voiceChoice
                VoiceRow(option: option, isSelected: isSelected, isPreparing: preview.isRunning && isSelected) {
                    conversionStore.select(option.choice)
                } onPreview: {
                    conversionStore.select(option.choice)
                    Task { await preview.play(configuration: conversionStore.activeConfiguration) }
                }
                .disabled(preview.isRunning)
            }
        }
    }

    // MARK: The queue

    private var queue: some View {
        let waiting = libraryStore.conversionQueue.compactMap { id in libraryStore.books.first { $0.id == id } }
        return VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Voicing now").padding(.top, 14).padding(.bottom, 12)
            if let book = libraryStore.books.first(where: { $0.id == libraryStore.convertingBookID }) {
                VoicingNow(book: book) { onOpen(book) }
            } else {
                Text("Nothing. Open a book from the library and choose Voice this book.")
                    .font(.listr(13))
                    .foregroundStyle(palette.secondary)
            }
            if !waiting.isEmpty {
                SectionTitle("Next").padding(.top, 28).padding(.bottom, 8)
                LazyVStack(spacing: 2) {
                    ForEach(waiting) { book in
                        Button { onOpen(book) } label: {
                            HStack(spacing: 10) {
                                ListrCover(seed: book.title, imagePath: book.coverPath, cornerRadius: 2)
                                    .frame(width: 32, height: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(book.title).font(.listr(14, .medium)).foregroundStyle(palette.text)
                                    Text("\(book.chapters.count) chapters").font(.listr(12)).foregroundStyle(palette.secondary)
                                }
                                .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                        }
                        .buttonStyle(ListrRowStyle())
                    }
                }
                .padding(.horizontal, -10)
            }
        }
    }
}

struct SectionTitle: View {
    @Environment(\.palette) private var palette
    private let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.listr(14, .medium))
            .foregroundStyle(palette.text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A round button that reads one sentence with a voice.
struct SampleButton: View {
    @Environment(\.palette) private var palette
    let voice: String
    let isPreparing: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isPreparing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 13)).foregroundStyle(palette.text)
                }
            }
            .frame(width: 36, height: 36)
            .background(palette.hover, in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Listen to a sample of \(voice)")
        .accessibilityLabel(isPreparing ? "Preparing a sample of \(voice)" : "Listen to a sample of \(voice)")
    }
}

private struct VoiceRow: View {
    @Environment(\.palette) private var palette

    let option: VoiceOption
    let isSelected: Bool
    let isPreparing: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void

    var body: some View {
        // The sample button lies on the row, not in it: a button inside a button never gets the click.
        Button(action: onSelect) {
            HStack(spacing: 12) {
                Color.clear.frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.name).font(.listr(14, .medium)).foregroundStyle(palette.text)
                    Text(option.detail).font(.listr(12)).foregroundStyle(palette.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected ? palette.text : palette.faint)
            }
            .frame(height: 56)
        }
        .buttonStyle(ListrRowStyle())
        .accessibilityLabel("\(option.name), \(option.detail)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .overlay(alignment: .leading) {
            SampleButton(voice: option.name, isPreparing: isPreparing, action: onPreview).padding(.leading, 10)
        }
        .padding(.horizontal, -10)
    }
}

private struct VoicingNow: View {
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(\.palette) private var palette

    let book: Book
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ListrCover(seed: book.title, imagePath: book.coverPath)
                    .frame(width: 64, height: 96)
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title).font(.listr(14, .medium)).foregroundStyle(palette.text).lineLimit(3)
                    Text("\(libraryStore.voicedCount(book)) of \(book.chapters.count) chapters")
                        .font(.listr(12))
                        .monospacedDigit()
                        .foregroundStyle(palette.secondary)
                }
            }
            ProgressLine(value: book.progress)
            HStack(spacing: 8) {
                Button(book.resumeChapter == nil ? "Open" : "Listen", action: onOpen)
                    .buttonStyle(.listrPrimary)
                Button("Stop") { libraryStore.cancelConversion() }
                    .buttonStyle(.listrSecondary)
                    .help("Stop voicing and clear the queue. Finished chapters are kept.")
            }
            .padding(.top, 4)
        }
    }
}
