import Foundation

struct PersistedLibrary: Codable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = currentSchemaVersion
    var books: [Book]
    var selectedBookID: Book.ID?

    init(
        schemaVersion: Int = Self.currentSchemaVersion,
        books: [Book],
        selectedBookID: Book.ID?
    ) {
        self.schemaVersion = schemaVersion
        self.books = books
        self.selectedBookID = selectedBookID
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case books
        case selectedBookID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        books = try container.decode([Book].self, forKey: .books)
        selectedBookID = try container.decodeIfPresent(Book.ID.self, forKey: .selectedBookID)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
        try container.encode(books, forKey: .books)
        try container.encodeIfPresent(selectedBookID, forKey: .selectedBookID)
    }
}

struct LibraryPersistenceService: Sendable {
    struct UnsupportedSchemaError: LocalizedError {
        let foundVersion: Int

        var errorDescription: String? {
            "This library was saved by a newer version of Verso (schema \(foundVersion)). Update the app to open it."
        }
    }

    let fileURL: URL

    static var applicationSupport: LibraryPersistenceService {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return LibraryPersistenceService(fileURL: baseURL.appending(path: "ListrDesktop/library.json"))
    }

    func load() throws -> PersistedLibrary {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return PersistedLibrary(books: [], selectedBookID: nil)
        }

        let data = try Data(contentsOf: fileURL)
        let persisted = try JSONDecoder.listr.decode(PersistedLibrary.self, from: data)
        if persisted.schemaVersion > PersistedLibrary.currentSchemaVersion {
            throw UnsupportedSchemaError(foundVersion: persisted.schemaVersion)
        }
        // ponytail: current schema is 1; add step-up migrations here when version 2 exists
        return persisted
    }

    /// `load`, keeping a copy of every library that opened, and falling back on that copy when the
    /// file turns out damaged or is gone. The damaged file is renamed, never overwritten. `notice` is what the
    /// user should know about it. Throws, touching nothing, when the file is a newer version's or
    /// cannot be read at all.
    func loadOrRecover() throws -> (library: PersistedLibrary, notice: String?) {
        let folder = fileURL.deletingLastPathComponent()
        let backupURL = folder.appending(path: "library.backup.json")
        func restoreBackup() throws -> PersistedLibrary? {
            guard let library = try? LibraryPersistenceService(fileURL: backupURL).load(), !library.books.isEmpty else { return nil }
            try FileManager.default.copyItem(at: backupURL, to: fileURL)
            return library
        }

        if !FileManager.default.fileExists(atPath: fileURL.path), let library = try restoreBackup() {
            return (library, "The library file was missing, so it was restored from the copy made at the last launch.")
        }
        do {
            let library = try load()
            if !library.books.isEmpty {
                // Copied beside the old backup, then renamed over it: a failed copy leaves the old one.
                let freshURL = folder.appending(path: "library.backup.new.json")
                try? FileManager.default.removeItem(at: freshURL)
                if (try? FileManager.default.copyItem(at: fileURL, to: freshURL)) != nil { // a clone on APFS: takes no time or space
                    rename(freshURL.path, backupURL.path)
                }
            }
            return (library, nil)
        } catch let damage as DecodingError {
            let damagedURL = folder.appending(path: "library.damaged-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: fileURL, to: damagedURL)
            let kept = "The damaged file is kept as \(damagedURL.lastPathComponent)."

            guard let library = try restoreBackup() else {
                return (PersistedLibrary(books: [], selectedBookID: nil), "The library file is damaged and has no backup yet. \(kept) \(damage.localizedDescription)")
            }
            return (library, "The library file was damaged, so it was restored from the copy made at the last launch. \(kept)")
        }
    }

    func save(_ library: PersistedLibrary) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Written to a file of its own and renamed over the old one in one step: a quit or a second
        // save midway never leaves the disk without a whole library.json.
        try JSONEncoder.listr.encode(library).write(to: fileURL, options: .atomic)
    }
}

private extension JSONEncoder {
    static var listr: JSONEncoder {
        let encoder = JSONEncoder()
        // Compact: the file runs to ~100 MB, and pretty printing makes every save slower and bigger.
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
