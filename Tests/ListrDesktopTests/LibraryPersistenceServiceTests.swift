import Foundation
import Testing
@testable import ListrDesktop

@Suite("Library persistence")
struct LibraryPersistenceServiceTests {
    @Test("saves and loads library JSON")
    func savesAndLoadsLibrary() throws {
        let directory = try TemporaryDirectory()
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        let selectedID = UUID()
        let book = Book(
            id: selectedID,
            title: "Saved Book",
            author: "Saved Author",
            chapterCount: 1,
            duration: 0,
            status: .imported,
            progress: 0,
            addedAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourcePath: "/tmp/saved.fb2",
            chapters: [
                Chapter(id: UUID(), index: 1, title: "One", text: "Chapter text", status: .pending, audioPath: nil, timingPath: nil)
            ]
        )

        try service.save(PersistedLibrary(books: [book], selectedBookID: selectedID))
        let loaded = try service.load()

        #expect(loaded.selectedBookID == selectedID)
        #expect(loaded.schemaVersion == PersistedLibrary.currentSchemaVersion)
        #expect(loaded.books.count == 1)
        #expect(loaded.books[0].title == "Saved Book")
        #expect(loaded.books[0].chapters[0].text == "Chapter text")
    }

    @Test("rejects library JSON with a future schema version")
    func rejectsFutureSchemaVersion() throws {
        let directory = try TemporaryDirectory()
        let fileURL = directory.url.appending(path: "library.json")
        try #"{"schemaVersion": 2, "books": []}"#.write(to: fileURL, atomically: true, encoding: .utf8)
        let service = LibraryPersistenceService(fileURL: fileURL)

        #expect(throws: LibraryPersistenceService.UnsupportedSchemaError.self) {
            try service.load()
        }
    }

    @MainActor
    @Test("loads legacy library JSON and repairs missing generated files")
    func loadsLegacyLibraryAndRepairsMissingAudio() async throws {
        let directory = try TemporaryDirectory()
        let fileURL = directory.url.appending(path: "library.json")
        let selectedID = UUID()
        let chapterID = UUID()
        let missingAudioPath = directory.url.appending(path: "missing.aiff").path
        let legacyJSON = """
        {
          "books": [
            {
              "id": "\(selectedID.uuidString)",
              "title": "Legacy Book",
              "author": "Legacy Author",
              "chapterCount": 99,
              "duration": 120,
              "status": "Ready",
              "progress": 1,
              "addedAt": "2023-11-14T22:13:20Z",
              "sourcePath": null,
              "chapters": [
                {
                  "id": "\(chapterID.uuidString)",
                  "index": 1,
                  "title": "One",
                  "text": "Chapter text",
                  "status": "Ready",
                  "audioPath": "\(missingAudioPath)",
                  "timingPath": "\(directory.url.appending(path: "missing.timing.json").path)",
                  "resumePosition": 42
                }
              ]
            }
          ],
          "selectedBookID": "\(selectedID.uuidString)"
        }
        """
        try legacyJSON.write(to: fileURL, atomically: true, encoding: .utf8)

        let store = LibraryStore(
            persistence: LibraryPersistenceService(fileURL: fileURL),
            ttsService: FakeTTSServiceForPersistence(),
            audioRootURL: directory.url
        )

        await store.loadPersistedLibraryIfNeeded()

        let repaired = try #require(store.selectedBook)
        #expect(repaired.id == selectedID)
        #expect(repaired.chapterCount == 1)
        #expect(repaired.status == .imported)
        #expect(repaired.progress == 0)
        #expect(repaired.duration == 0)
        #expect(repaired.chapters[0].status == .pending)
        #expect(repaired.chapters[0].audioPath == nil)
        #expect(repaired.chapters[0].timingPath == nil)
        #expect(repaired.chapters[0].resumePosition == nil)
        #expect(repaired.chapters[0].lastError == "Generated audio file is missing. Convert this chapter again.")
    }

    @MainActor
    @Test("quitting before the library has loaded does not replace it")
    func quitBeforeLoad() throws {
        let directory = try TemporaryDirectory()
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        try service.save(PersistedLibrary(books: [book("Kept")], selectedBookID: nil))

        LibraryStore(persistence: service, audioRootURL: directory.url).prepareToQuit()

        #expect(try service.load().books.map(\.title) == ["Kept"])
    }

    @MainActor
    @Test("a library from a newer version is left as it is")
    func newerLibraryIsUntouched() async throws {
        let directory = try TemporaryDirectory()
        let fileURL = directory.url.appending(path: "library.json")
        let newer = #"{"schemaVersion": 2, "books": []}"#
        try newer.write(to: fileURL, atomically: true, encoding: .utf8)
        let store = LibraryStore(persistence: LibraryPersistenceService(fileURL: fileURL), audioRootURL: directory.url)

        await store.loadPersistedLibraryIfNeeded()
        store.prepareToQuit()

        #expect(store.persistenceError != nil)
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == newer)
    }

    @MainActor
    @Test("a damaged library comes back from the copy of the last launch, and is kept aside")
    func restoresDamagedLibrary() async throws {
        let directory = try TemporaryDirectory()
        let fileURL = directory.url.appending(path: "library.json")
        let service = LibraryPersistenceService(fileURL: fileURL)
        try service.save(PersistedLibrary(books: [book("Kept")], selectedBookID: nil))
        _ = try service.loadOrRecover() // the last launch
        try Data(#"{"books": [trunc"#.utf8).write(to: fileURL)

        let store = LibraryStore(persistence: service, audioRootURL: directory.url)
        await store.loadPersistedLibraryIfNeeded()
        store.prepareToQuit()

        #expect(store.persistenceError?.contains("restored") == true)
        #expect(try service.load().books.map(\.title) == ["Kept"])
        let damaged = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.url.path).first { $0.hasPrefix("library.damaged-") })
        #expect(try String(contentsOf: directory.url.appending(path: damaged), encoding: .utf8) == #"{"books": [trunc"#)
    }

    @Test("a library file that is gone comes back from the copy, which a failed new copy does not cost")
    func restoresMissingLibrary() throws {
        let directory = try TemporaryDirectory()
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        #expect(try service.loadOrRecover().notice == nil) // the first launch ever
        for title in ["Old", "Kept"] { // the second copy replaces the first
            try service.save(PersistedLibrary(books: [book(title)], selectedBookID: nil))
            _ = try service.loadOrRecover()
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.url.path).sorted() == ["library.backup.json", "library.json"])
        try FileManager.default.removeItem(at: service.fileURL)

        let (library, notice) = try service.loadOrRecover()

        #expect(library.books.map(\.title) == ["Kept"])
        #expect(notice?.contains("missing") == true)
        #expect(try service.load().books.map(\.title) == ["Kept"])
    }

    @MainActor
    @Test("a book imported before or while the library loads is neither lost nor added twice")
    func importDuringLoad() async throws {
        let directory = try TemporaryDirectory()
        let source = directory.url.appending(path: "Kept.txt")
        try "Some text.".write(to: source, atomically: true, encoding: .utf8)
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        let first = LibraryStore(persistence: nil, audioRootURL: directory.url)
        await first.importBook(from: source)
        try service.save(PersistedLibrary(books: first.books, selectedBookID: nil))

        let other = directory.url.appending(path: "Other.txt")
        try "More text.".write(to: other, atomically: true, encoding: .utf8)

        let early = LibraryStore(persistence: service, audioRootURL: directory.url)
        await early.importBook(from: source) // nothing has asked for the library yet
        #expect(early.books.count == 1)
        #expect(early.importError != nil)
        await early.importBook(from: other)
        await early.loadPersistedLibraryIfNeeded()
        #expect(early.books.map(\.title) == ["Other", "Kept"])

        let slow = LibraryStore(persistence: service, audioRootURL: directory.url)
        async let loading: Void = slow.loadPersistedLibraryIfNeeded()
        async let importing: Void = slow.importBook(from: source)
        _ = await (loading, importing)
        #expect(slow.books.filter { $0.title == "Kept" }.count == 1)
    }

    @MainActor
    @Test("a library that cannot be saved says so, and files of an unfinished run are cleared")
    func reportsFailedSave() async throws {
        let directory = try TemporaryDirectory()
        let unfinished = directory.url.appending(path: "Audio/book/.tmp-1.wav")
        try FileManager.default.createDirectory(at: unfinished.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("half".utf8).write(to: unfinished)
        let folder = directory.url.appending(path: "library")
        let service = LibraryPersistenceService(fileURL: folder.appending(path: "library.json"))
        let removable = book("Removable")
        try service.save(PersistedLibrary(books: [removable], selectedBookID: nil))
        let store = LibraryStore(persistence: service, audioRootURL: directory.url.appending(path: "Audio"))
        await store.loadPersistedLibraryIfNeeded()
        #expect(!FileManager.default.fileExists(atPath: unfinished.path))

        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder) // a file where the folder should be: nothing can be written
        store.removeBook(id: removable.id)
        for _ in 0..<100 where store.persistenceError == nil { try await Task.sleep(for: .milliseconds(20)) }

        #expect(store.persistenceError?.contains("could not be saved") == true)
    }

    private func book(_ title: String) -> Book {
        Book(id: UUID(), title: title, author: "A", chapterCount: 0, duration: 0, status: .imported, progress: 0, addedAt: .now)
    }
}

@MainActor
private struct FakeTTSServiceForPersistence: TTSService {
    func synthesize(chapterText: String, configuration: TTSConfiguration, to outputURL: URL) async throws -> URL {
        outputURL
    }
}

private struct TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}
