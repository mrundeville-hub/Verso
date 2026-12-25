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
        let loaded = try LibraryPersistenceService(fileURL: service.fileURL).loadOrRecover().library

        #expect(loaded.selectedBookID == selectedID)
        #expect(loaded.books.count == 1)
        #expect(loaded.books[0].title == "Saved Book")
        #expect(loaded.books[0].chapters[0].text == "Chapter text")
    }

    @Test("rejects library JSON with a future schema version")
    func rejectsFutureSchemaVersion() throws {
        let directory = try TemporaryDirectory()
        let fileURL = directory.url.appending(path: "library.json")
        try #"{"schemaVersion": 3, "books": []}"#.write(to: fileURL, atomically: true, encoding: .utf8)
        let service = LibraryPersistenceService(fileURL: fileURL)

        #expect(throws: LibraryPersistenceService.UnsupportedSchemaError.self) {
            try service.loadOrRecover()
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
        #expect(repaired.chapters[0].resumePosition == 42) // the listener's place outlives the audio
        #expect(repaired.chapters[0].lastError == "Generated audio file is missing. Convert this chapter again.")
    }

    @MainActor
    @Test("a library brought from another Mac finds its audio, timing and cover, and measures the audio once")
    func findsMovedAudio() async throws {
        let directory = try TemporaryDirectory()
        let id = UUID()
        let folder = directory.url.appending(path: id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["001-One.m4a", "001-One.timing.json", "cover"] { try Data("x".utf8).write(to: folder.appending(path: name)) }
        let old = "/Users/someone-else/Audio/\(id.uuidString)/"
        var moved = book("Moved", id: id)
        moved.coverPath = old + "cover"
        moved.chapters = [Chapter(id: UUID(), index: 1, title: "One", text: "Text", status: .ready, audioPath: old + "001-One.m4a", timingPath: old + "001-One.timing.json", audioDuration: 90, resumePosition: 42)]
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        try service.save(PersistedLibrary(books: [moved], selectedBookID: nil))

        let store = LibraryStore(persistence: service, audioRootURL: directory.url)
        await store.loadPersistedLibraryIfNeeded()

        let chapter = store.books[0].chapters[0]
        #expect(chapter.isReady)
        #expect(chapter.audioPath == folder.appending(path: "001-One.m4a").path)
        #expect(chapter.timingPath == folder.appending(path: "001-One.timing.json").path)
        #expect(chapter.resumePosition == 42)
        #expect(store.books[0].coverPath == folder.appending(path: "cover").path)
        #expect(store.books[0].duration == 90) // "x" is not audio: the saved length was used
    }

    @MainActor
    @Test("quitting before the library has loaded does not replace it")
    func quitBeforeLoad() throws {
        let directory = try TemporaryDirectory()
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        try service.save(PersistedLibrary(books: [book("Kept")], selectedBookID: nil))

        LibraryStore(persistence: service, audioRootURL: directory.url).prepareToQuit()

        #expect(try service.loadOrRecover().library.books.map(\.title) == ["Kept"])
    }

    @MainActor
    @Test("a library from a newer version is left as it is")
    func newerLibraryIsUntouched() async throws {
        let directory = try TemporaryDirectory()
        let fileURL = directory.url.appending(path: "library.json")
        let newer = #"{"schemaVersion": 3, "books": []}"#
        try newer.write(to: fileURL, atomically: true, encoding: .utf8)
        let store = LibraryStore(persistence: LibraryPersistenceService(fileURL: fileURL), audioRootURL: directory.url)

        await store.loadPersistedLibraryIfNeeded()
        store.prepareToQuit()

        #expect(store.persistenceError != nil)
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == newer)
    }

    @MainActor
    @Test("a damaged or missing book comes back from the copy of the last launch, and the others are as they were")
    func restoresDamagedBook() async throws {
        let directory = try TemporaryDirectory()
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        let books = [book("Whole"), book("Damaged"), book("Gone")]
        try service.save(PersistedLibrary(books: books, selectedBookID: nil))
        _ = try service.loadOrRecover() // the last launch
        try Data(#"{"title": "trunc"#.utf8).write(to: file(of: books[1], in: directory))
        try FileManager.default.removeItem(at: file(of: books[2], in: directory))

        let store = LibraryStore(persistence: service, audioRootURL: directory.url)
        await store.loadPersistedLibraryIfNeeded()

        #expect(store.persistenceError?.contains("“Damaged”, “Gone”") == true)
        #expect(store.books.map(\.title) == ["Whole", "Damaged", "Gone"])
        let kept = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.url.appending(path: "Books").path).first { $0.contains(".damaged-") })
        #expect(try String(contentsOf: directory.url.appending(path: "Books/\(kept)"), encoding: .utf8) == #"{"title": "trunc"#)
        let again = try LibraryPersistenceService(fileURL: service.fileURL).loadOrRecover()
        #expect(again.library.books.map(\.title) == ["Whole", "Damaged", "Gone"])
        #expect(again.notice == nil)
    }

    @Test("without its list, or without the folder of books, the library is still whole", arguments: ["damaged list", "no list", "no books", "nothing but the copy", "half restored"])
    func survivesLostParts(lost: String) throws {
        let directory = try TemporaryDirectory()
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        #expect(try service.loadOrRecover().notice == nil) // the first launch ever
        var older = book("Older")
        older.addedAt = Date(timeIntervalSince1970: 0)
        try service.save(PersistedLibrary(books: [book("Newer"), older], selectedBookID: nil))
        _ = try service.loadOrRecover()
        if lost == "damaged list" { try Data("{".utf8).write(to: service.fileURL) }
        if lost == "no list" || lost == "nothing but the copy" { try FileManager.default.removeItem(at: service.fileURL) }
        if lost == "no books" || lost == "nothing but the copy" { try FileManager.default.removeItem(at: directory.url.appending(path: "Books")) }

        if lost == "half restored" {
            try FileManager.default.removeItem(at: service.fileURL)
            try FileManager.default.removeItem(at: file(of: older, in: directory))
        }

        #expect(try service.loadOrRecover().library.books.map(\.title) == ["Newer", "Older"])
        #expect(try service.loadOrRecover().notice == nil)
    }

    @Test("a library in one file is split into books, and stays whole as a copy")
    func splitsOldLibrary() throws {
        let directory = try TemporaryDirectory()
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        var books = [book("One"), book("Two")]
        books[1].addedAt = Date(timeIntervalSince1970: 0)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let old = Data(#"{"schemaVersion": 1, "selectedBookID": "\#(books[1].id)", "books": \#(String(decoding: try encoder.encode(books), as: UTF8.self))}"#.utf8)
        try old.write(to: service.fileURL)
        // Nothing can be written: the old file has to stay as it is.
        let blocker = directory.url.appending(path: "Books")
        try Data().write(to: blocker)
        #expect(throws: (any Error).self) { try service.loadOrRecover() }
        #expect(try Data(contentsOf: service.fileURL) == old)
        try FileManager.default.removeItem(at: blocker)

        for _ in 1...2 { // the launch that splits it, and the next one
            let (library, notice) = try service.loadOrRecover()
            #expect(library.books.map(\.title) == ["One", "Two"])
            #expect(library.selectedBookID == books[1].id)
            #expect(notice == nil)
        }
        #expect(try Data(contentsOf: service.fileURL).count < 500)
        #expect(try Data(contentsOf: directory.url.appending(path: "library.backup.json")) == old)

        // A book lost with its newer copy comes back from the old file.
        for name in ["Books", "Books.backup"] { try Data().write(to: directory.url.appending(path: "\(name)/\(books[0].id.uuidString).json")) }
        #expect(try service.loadOrRecover().library.books.map(\.title) == ["One", "Two"])

        // A version 1 library that is damaged comes back from its copy, also when the split fails at first.
        for name in ["Books", "Books.backup"] { try FileManager.default.removeItem(at: directory.url.appending(path: name)) }
        try old.dropLast(9).write(to: service.fileURL)
        let folder = directory.url.appending(path: "Books")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
        let (library, notice) = try service.loadOrRecover()
        #expect(library.books.map(\.title) == ["One", "Two"])
        #expect(notice?.contains("damaged") == true && notice?.contains("Restored") == true && notice?.contains("could not be saved") == true)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try encoder.encode(books[1]).write(to: file(of: books[1], in: directory)) // as far as it got
        let (whole, restored) = try service.loadOrRecover()
        #expect(whole.books.map(\.title) == ["One", "Two"])
        #expect(restored?.contains("“One”") == true)
        #expect(try service.loadOrRecover().notice == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.url.path).filter { $0.hasSuffix(".new") }.isEmpty)
    }

    @Test("a save writes only the book that changed, and a removed book does not come back")
    func savesOnlyWhatChanged() throws {
        let directory = try TemporaryDirectory()
        let service = LibraryPersistenceService(fileURL: directory.url.appending(path: "library.json"))
        var books = [book("Same"), book("Changed"), book("Removed")]
        try service.save(PersistedLibrary(books: books, selectedBookID: nil))
        let marker = Data("not written again".utf8)
        try marker.write(to: file(of: books[0], in: directory))
        try marker.write(to: service.fileURL)

        books[1].title = "New title"
        try service.save(PersistedLibrary(books: books, selectedBookID: nil))
        #expect(try Data(contentsOf: file(of: books[0], in: directory)) == marker)
        #expect(try Data(contentsOf: service.fileURL) == marker)

        try service.save(PersistedLibrary(books: [books[1]], selectedBookID: nil))
        #expect(try service.loadOrRecover().library.books.map(\.title) == ["New title"])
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
        async let importing = slow.importBook(from: source)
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

    private func file(of book: Book, in directory: TemporaryDirectory) -> URL {
        directory.url.appending(path: "Books/\(book.id.uuidString).json")
    }

    private func book(_ title: String, id: UUID = UUID()) -> Book {
        Book(id: id, title: title, author: "A", chapterCount: 0, duration: 0, status: .imported, progress: 0, addedAt: .now)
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
