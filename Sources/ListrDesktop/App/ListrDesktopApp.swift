import SwiftUI

@main
struct ListrDesktopApp: App {
    @State private var libraryStore: LibraryStore
    @State private var conversionStore: ConversionStore
    @State private var playbackStore: PlaybackStore
    @State private var overlayStore = OverlayStore()
    @State private var statsStore: ListeningStatsStore
    @State private var overlayWindowController = OverlayWindowController()
    @AppStorage(PageColumns.notesKey) private var showsNotes = true
    @AppStorage(PageColumns.sidebarKey) private var showsSidebar = true

    // Wired here and not in a view: playback goes on with the window closed, and so must saving.
    init() {
        let library = LibraryStore(), conversion = ConversionStore(), playback = PlaybackStore(), stats = ListeningStatsStore()
        _libraryStore = State(initialValue: library)
        _conversionStore = State(initialValue: conversion)
        _playbackStore = State(initialValue: playback)
        _statsStore = State(initialValue: stats)

        playback.onListened = { stats.add($0) }
        playback.onPosition = { bookID, chapterID, position, force in
            library.updatePlaybackPosition(bookID: bookID, chapterID: chapterID, position: position, force: force)
        }
        playback.onChapterFinished = { bookID, chapterID in
            // Finished chapter restarts from the top next time.
            library.updatePlaybackPosition(bookID: bookID, chapterID: chapterID, position: 0)
            guard let next = library.books.first(where: { $0.id == bookID })?.chapter(after: chapterID) else { return }
            playback.play(bookID: bookID, chapter: next, speed: conversion.speed)
        }
        playback.onSkipChapter = { direction in
            guard
                let chapterID = playback.currentChapterID,
                let book = library.books.first(where: { $0.id == playback.currentBookID }),
                let chapter = direction > 0 ? book.chapter(after: chapterID) : book.chapter(before: chapterID)
            else { return }
            playback.play(bookID: book.id, chapter: chapter, speed: conversion.speed)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                playback.stop()
                library.prepareToQuit()
            }
        }
    }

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
}
