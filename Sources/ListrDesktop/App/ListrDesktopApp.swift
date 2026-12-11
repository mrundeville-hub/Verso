import SwiftUI

@main
struct ListrDesktopApp: App {
    @State private var libraryStore = LibraryStore()
    @State private var conversionStore = ConversionStore()
    @State private var playbackStore = PlaybackStore()
    @State private var overlayStore = OverlayStore()
    @State private var statsStore = ListeningStatsStore()
    @State private var overlayWindowController = OverlayWindowController()
    @AppStorage(PageColumns.notesKey) private var showsNotes = true
    @AppStorage(PageColumns.sidebarKey) private var showsSidebar = true

    var body: some Scene {
        WindowGroup("Verso", id: "main") {
            ContentView()
                .environment(libraryStore)
                .environment(conversionStore)
                .environment(playbackStore)
                .environment(overlayStore)
                .environment(statsStore)
                .frame(minWidth: 760, minHeight: 520)
                .onAppear {
                    playbackStore.onListened = { statsStore.add($0) }
                    playbackStore.onChapterFinished = { bookID, chapterID in
                        autoAdvance(bookID: bookID, finishedChapterID: chapterID)
                    }
                    playbackStore.onSkipChapter = { direction in
                        guard
                            let chapterID = playbackStore.currentChapterID,
                            let book = libraryStore.books.first(where: { $0.id == playbackStore.currentBookID }),
                            let chapter = direction > 0 ? book.chapter(after: chapterID) : book.chapter(before: chapterID)
                        else { return }
                        playbackStore.play(bookID: book.id, chapter: chapter, speed: conversionStore.speed)
                    }
                    if overlayStore.isPresented {
                        presentOverlay()
                    }
                }
                .onChange(of: overlayStore.isPresented) { _, isPresented in
                    if isPresented {
                        presentOverlay()
                    } else {
                        overlayWindowController.dismiss()
                    }
                }
        }
        // The title bar disappears into the page; the window buttons stay.
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1320, height: 880)
        .defaultPosition(.center)
        Settings {
            SettingsView()
                .environment(conversionStore)
                .frame(width: 520)
                .fixedSize(horizontal: false, vertical: true) // window hugs the form
        }
        .commands {
            CommandGroup(after: .sidebar) {
                Button(showsNotes ? "Hide Notes" : "Show Notes") { showsNotes.toggle() }
                    .keyboardShortcut("s", modifiers: [.control, .command])
                Button(showsSidebar ? "Hide Sidebar" : "Show Sidebar") { showsSidebar.toggle() }
                    .keyboardShortcut("s", modifiers: [.option, .command])
            }
            CommandMenu("Reading Overlay") {
                Button(overlayStore.isPresented ? "Hide Overlay" : "Show Overlay") {
                    overlayStore.toggle()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }
        }
    }

    private func presentOverlay() {
        overlayWindowController.present(
            overlayStore: overlayStore,
            playbackStore: playbackStore,
            libraryStore: libraryStore,
            conversionStore: conversionStore
        )
    }

    private func autoAdvance(bookID: Book.ID, finishedChapterID: Chapter.ID) {
        guard let book = libraryStore.books.first(where: { $0.id == bookID }) else { return }

        // Finished chapter restarts from the top next time.
        libraryStore.updatePlaybackPosition(bookID: bookID, chapterID: finishedChapterID, position: 0)

        guard let next = book.chapter(after: finishedChapterID) else { return }
        playbackStore.play(bookID: bookID, chapter: next, speed: conversionStore.speed)
    }
}
