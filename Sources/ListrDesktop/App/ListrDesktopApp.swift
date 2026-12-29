import SwiftUI

@main
struct ListrDesktopApp: App {
    @State private var libraryStore: LibraryStore
    @State private var conversionStore: ConversionStore
    @State private var playbackStore: PlaybackStore
    @State private var overlayStore = OverlayStore()
    @State private var statsStore: ListeningStatsStore
    @State private var overlayWindowController = OverlayWindowController()
    @State private var updateStore = UpdateStore()
    @FocusedValue(\.isAddingBook) private var isAddingBook

    // Wired here and not in a view: playback goes on with the window closed, and so must saving.
    init() {
        // Dark whatever the system is set to: windows, menus, dialogs and the floating window alike.
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)

        let library = LibraryStore(), conversion = ConversionStore(), playback = PlaybackStore(), stats = ListeningStatsStore()
        _libraryStore = State(initialValue: library)
        _conversionStore = State(initialValue: conversion)
        _playbackStore = State(initialValue: playback)
        _statsStore = State(initialValue: stats)

        playback.onListened = { stats.add($0) }
        playback.connect(to: library, speed: { conversion.speed })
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
            CommandGroup(after: .appInfo) {
                Button(updateStore.menuTitle) { Task { await updateStore.check() } }
                    .disabled(updateStore.phase != .idle)
            }
            CommandGroup(after: .newItem) {
                Button("Add Book…") { isAddingBook?.wrappedValue = true }
                    .keyboardShortcut("o")
                    .disabled(isAddingBook == nil)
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
