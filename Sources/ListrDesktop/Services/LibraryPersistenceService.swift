import Foundation

struct PersistedLibrary: Sendable {
    var books: [Book]
    var selectedBookID: Book.ID?
}

/// What `library.json` holds: the books in their order. Each book is in a file of its own.
private struct LibraryList: Codable, Equatable {
    static let currentSchemaVersion = 2

    var bookIDs: [Book.ID]
    var selectedBookID: Book.ID?
    /// Version 1 kept every book here. It is still written, empty: without it, older versions of
    /// the app would take this file for a damaged one, not for a newer one.
    var books: [Book] = []

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, bookIDs, selectedBookID, books
    }

    init(_ library: PersistedLibrary) {
        bookIDs = library.books.map(\.id)
        selectedBookID = library.selectedBookID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        guard schemaVersion <= Self.currentSchemaVersion else {
            throw LibraryPersistenceService.UnsupportedSchemaError(foundVersion: schemaVersion)
        }
        bookIDs = try container.decodeIfPresent([Book.ID].self, forKey: .bookIDs) ?? []
        selectedBookID = try container.decodeIfPresent(Book.ID.self, forKey: .selectedBookID)
        books = try container.decode([Book].self, forKey: .books)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
        try container.encode(bookIDs, forKey: .bookIDs)
        try container.encodeIfPresent(selectedBookID, forKey: .selectedBookID)
        try container.encode(books, forKey: .books)
    }
}

/// The library on disk: `library.json` lists the books, `Books/<id>.json` is one book with its text.
/// `Books.backup` is a copy of that folder from the last launch.
final class LibraryPersistenceService: @unchecked Sendable { // `lock` guards what changes
    struct UnsupportedSchemaError: LocalizedError {
        let foundVersion: Int

        var errorDescription: String? {
            "This library was saved by a newer version of Verso (schema \(foundVersion)). Update the app to open it."
        }
    }

    let fileURL: URL
    private let booksURL: URL
    private let booksBackupURL: URL
    /// The whole library as version 1 left it. Never changed again once the books have their own files.
    private let oldBackupURL: URL

    private let lock = NSLock()
    /// What the disk holds, so that a save writes only what differs from it.
    private var savedBooks: [Book.ID: Book] = [:]
    private var savedList: LibraryList?

    init(fileURL: URL) {
        self.fileURL = fileURL
        let folder = fileURL.deletingLastPathComponent()
        booksURL = folder.appending(path: "Books")
        booksBackupURL = folder.appending(path: "Books.backup")
        oldBackupURL = folder.appending(path: "library.backup.json")
    }

    static var applicationSupport: LibraryPersistenceService {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return LibraryPersistenceService(fileURL: baseURL.appending(path: "ListrDesktop/library.json"))
    }

    /// Opens the library, and keeps a copy of it. A file that is damaged or gone is replaced from
    /// the copy of the last launch; the damaged one is renamed, never overwritten. `notice` is what
    /// the user should know about it. Throws, changing nothing, when the library is a newer
    /// version's or a file cannot be read at all.
    func loadOrRecover() throws -> (library: PersistedLibrary, notice: String?) {
        lock.lock()
        defer { lock.unlock() }
        savedBooks = [:]
        savedList = nil
        var notices: [String] = []

        var list: LibraryList?
        do {
            list = try read(LibraryList.self, at: fileURL)
            if list?.books.isEmpty == false { keepCopy(of: fileURL, at: oldBackupURL) }
        } catch is DecodingError {
            notices.append("The library file was damaged. It is kept as \(try setAside(fileURL)).")
        }

        var filedIDs = try bookIDs(in: booksURL)
        if list == nil {
            // The folder alone may be only a part, left by a restore that was interrupted.
            filedIDs.formUnion(try bookIDs(in: booksBackupURL))
            if filedIDs.isEmpty, let old = try? read(LibraryList.self, at: oldBackupURL), !old.books.isEmpty {
                try FileManager.default.copyItem(at: oldBackupURL, to: fileURL) // whole until the split ends
                list = old
                notices.append("The library was restored from the last copy of it.")
            }
        }

        var books = list?.books ?? []
        if books.isEmpty {
            let listedIDs = list?.bookIDs ?? []
            // A file the list does not have is a book added just before a crash, or the list is gone.
            let unlisted = try readBooks(filedIDs.subtracting(listedIDs), notices: &notices)
            books = try unlisted.sorted { $0.addedAt > $1.addedAt } + readBooks(listedIDs, notices: &notices)
        }

        let library = PersistedLibrary(books: books, selectedBookID: list?.selectedBookID)
        do {
            // Gives each book of a version 1 library its own file, and puts back restored ones.
            try write(library)
            if !books.isEmpty { keepCopy(of: booksURL, at: booksBackupURL) }
        } catch {
            notices.append("The library could not be saved. \(error.localizedDescription)")
        }
        return (library, notices.isEmpty ? nil : notices.joined(separator: " "))
    }

    /// Writes the books that changed since the last load or save, and the list if it did.
    func save(_ library: PersistedLibrary) throws {
        lock.lock()
        defer { lock.unlock() }
        try write(library)
    }

    /// Books first, then the list, then the files of removed books: stopped anywhere, no book is
    /// lost, and `library.json` of version 1 stays whole until every book has its own file.
    private func write(_ library: PersistedLibrary) throws {
        try FileManager.default.createDirectory(at: booksURL, withIntermediateDirectories: true)
        for book in library.books where savedBooks[book.id] != book {
            try JSONEncoder.listr.encode(book).write(to: file(of: book.id, in: booksURL), options: .atomic)
            savedBooks[book.id] = book
        }
        let list = LibraryList(library)
        if list != savedList {
            try JSONEncoder.listr.encode(list).write(to: fileURL, options: .atomic)
            savedList = list
        }
        for id in Set(savedBooks.keys).subtracting(list.bookIDs) {
            let url = file(of: id, in: booksURL)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            savedBooks[id] = nil
        }
    }

    /// The books of these files, or of their copies where a file is damaged or gone.
    private func readBooks(_ ids: some Sequence<Book.ID>, notices: inout [String]) throws -> [Book] {
        var books: [Book] = []
        var restored: [String] = []
        var lost = 0
        lazy var oldBooks = (try? read(LibraryList.self, at: oldBackupURL))?.books ?? []
        for id in ids {
            let url = file(of: id, in: booksURL)
            do {
                if let book = try read(Book.self, at: url) {
                    books.append(book)
                    savedBooks[id] = book
                    continue
                }
            } catch is DecodingError {
                notices.append("The file of a book was damaged. It is kept as Books/\(try setAside(url)).")
            }
            if let book = (try? read(Book.self, at: file(of: id, in: booksBackupURL))) ?? oldBooks.first(where: { $0.id == id }) {
                books.append(book)
                restored.append("“\(book.title)”")
            } else {
                lost += 1
            }
        }
        if !restored.isEmpty {
            let titles = restored.prefix(3).joined(separator: ", ") + (restored.count > 3 ? " and \(restored.count - 3) more" : "")
            notices.append("Restored from the last copy: \(titles).")
        }
        if lost > 0 { notices.append("Books that could not be restored: \(lost). Import them again.") }
        return books
    }

    private func file(of id: Book.ID, in folder: URL) -> URL {
        folder.appending(path: "\(id.uuidString).json")
    }

    private func bookIDs(in folder: URL) throws -> Set<Book.ID> {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return Set(files.filter { $0.pathExtension == "json" }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
    }

    /// Nil when there is no such file.
    private func read<Value: Decodable>(_ type: Value.Type, at url: URL) throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder.listr.decode(type, from: Data(contentsOf: url))
    }

    /// Renames a damaged file and returns its new name.
    private func setAside(_ url: URL) throws -> String {
        let name = "\(url.deletingPathExtension().lastPathComponent).damaged-\(Int(Date().timeIntervalSince1970)).json"
        try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appending(path: name))
        return name
    }

    /// Copied beside the old copy, which goes only when the new one is there. On APFS a copy is a
    /// clone: it takes no time or space.
    private func keepCopy(of url: URL, at copyURL: URL) {
        let freshURL = copyURL.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: freshURL)
        guard (try? FileManager.default.copyItem(at: url, to: freshURL)) != nil else { return }
        try? FileManager.default.removeItem(at: copyURL)
        try? FileManager.default.moveItem(at: freshURL, to: copyURL)
    }
}

private extension JSONEncoder {
    static var listr: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var listr: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
