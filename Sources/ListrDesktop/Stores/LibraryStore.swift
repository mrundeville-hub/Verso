import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
final class LibraryStore {
    var books: [Book]
    var selectedBookID: Book.ID?
    var isImporting = false
    var isLoading = false
    var importError: String?
    var persistenceError: String?
    var conversionError: String?

    @ObservationIgnored private let persistence: LibraryPersistenceService?
    @ObservationIgnored private let ttsService: any TTSService
    @ObservationIgnored private let audioRootURL: URL
    @ObservationIgnored private var hasLoadedPersistedLibrary = false
    private var conversionTask: Task<Void, Never>? // observed: drives isConverting in the UI
    private(set) var convertingBookID: Book.ID?
    /// Books waiting their turn, in order. The one being converted is not in here.
    private(set) var conversionQueue: [Book.ID] = []
    @ObservationIgnored private var queueConfiguration: TTSConfiguration?
    @ObservationIgnored private var keepAwake: NSObjectProtocol?
    @ObservationIgnored private var conversionGeneration = 0
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var needsSave = false
    /// Off until the library on disk has been read: saving before that, or after a failed read,
    /// would replace it with an empty one.
    @ObservationIgnored private var canSave = false
    @ObservationIgnored private var hasReportedSaveFailure = false
    /// Chapters that have audio but are to be voiced again. They keep the old audio until then.
    private var regenerating: Set<Chapter.ID> = []

    init(
        books: [Book] = [],
        persistence: LibraryPersistenceService? = .applicationSupport,
        ttsService: any TTSService = SystemTTSService(),
        audioRootURL: URL? = nil
    ) {
        self.books = books
        self.persistence = persistence
        self.ttsService = ttsService
        self.audioRootURL = audioRootURL ?? Self.defaultAudioRootURL()
        self.selectedBookID = books.first?.id
    }

    var selectedBook: Book? {
        guard let selectedBookID else { return nil }
        return books.first { $0.id == selectedBookID }
    }

    var isConverting: Bool {
        conversionTask != nil
    }

    var canConvertSelectedBook: Bool {
        guard let selectedBook else { return false }
        return canConvert(selectedBook)
    }

    /// Not finished, and not already converting or waiting in the queue.
    func canConvert(_ book: Book) -> Bool {
        convertingBookID != book.id && !conversionQueue.contains(book.id)
            && book.chapters.contains { !$0.isReady || regenerating.contains($0.id) }
    }

    /// Chapters done, not counting the ones waiting to be voiced again.
    func voicedCount(_ book: Book) -> Int {
        book.chapters.filter { $0.isReady && !regenerating.contains($0.id) }.count
    }

    var canRegenerateSelectedBook: Bool {
        guard !isConverting, let selectedBook else { return false }
        return selectedBook.chapters.contains { $0.audioPath != nil || $0.timingPath != nil || $0.status == .ready }
    }

    func loadPersistedLibraryIfNeeded() async {
        guard !hasLoadedPersistedLibrary, let persistence else { return }
        hasLoadedPersistedLibrary = true
        isLoading = true
        persistenceError = nil
        defer { isLoading = false }

        do {
            let audioRootURL = audioRootURL
            let (persisted, notice, needsSave) = try await Task.detached(priority: .userInitiated) {
                Self.removeUnfinishedFiles(in: audioRootURL)
                var (library, notice) = try persistence.loadOrRecover()
                let saved = library.books
                library.books = Self.repaired(saved, audioRootURL: audioRootURL)
                return (library, notice, library.books != saved)
            }.value
            persistenceError = notice
            books = persisted.books
            selectedBookID = books.first { $0.id == persisted.selectedBookID }?.id ?? books.first?.id
            canSave = true

            if needsSave { saveLibrary() }
            Task { await refreshFromSourceFilesOnce() }
        } catch {
            persistenceError = "\(error.localizedDescription) The file is left as it is, and nothing is saved until it opens."
        }
    }

    /// What a quit or a crash in the middle of voicing leaves behind.
    nonisolated private static func removeUnfinishedFiles(in audioRootURL: URL) {
        let files = FileManager.default.enumerator(at: audioRootURL, includingPropertiesForKeys: nil)
        for case let url as URL in files ?? .init() where url.lastPathComponent.hasPrefix(".tmp-") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Books imported before the importer kept paragraphs and found every chapter are read again
    /// from their source file, once. Chapters are only replaced on books with no audio yet.
    /// v3: co-authors used to run together into one name.
    private func refreshFromSourceFilesOnce() async {
        let key = "library.refreshedFromSources.v3"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        func generatedFiles(_ book: Book) -> [URL] {
            let folder = audioRootURL.appendingPathComponent(book.id.uuidString)
            let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            return (files ?? []).filter { $0.lastPathComponent != "cover" }
        }
        func isUntouched(_ book: Book) -> Bool {
            book.chapters.allSatisfy { $0.audioPath == nil && $0.status == .pending && ($0.resumePosition ?? 0) == 0 }
                && generatedFiles(book).allSatisfy { $0.pathExtension == "json" }
        }
        let candidates = books.filter { $0.sourcePath != nil }
        var readAny = false

        for candidate in candidates {
            guard let path = candidate.sourcePath, let imported = try? await Task.detached(priority: .utility, operation: {
                try BookImportService().importBook(from: URL(fileURLWithPath: path))
            }).value else { continue }
            readAny = true

            guard let index = books.firstIndex(where: { $0.id == candidate.id }) else { continue }
            if books[index].coverPath == nil {
                books[index].coverPath = saveCover(imported.coverData, bookID: candidate.id)
            }
            if books[index].author.filter(\.isLetter).sorted() == imported.author.filter(\.isLetter).sorted() {
                books[index].author = imported.author
            }
            if isUntouched(books[index]), convertingBookID != candidate.id, !conversionQueue.contains(candidate.id) {
                // Word timings whose audio is gone would only be in the way of the new chapters.
                generatedFiles(books[index]).forEach { try? FileManager.default.removeItem(at: $0) }
                books[index].chapters = imported.chapters
                books[index].chapterCount = imported.chapters.count
            }
        }

        // Nothing readable (the files' folder may need a permission the user has not given yet):
        // try again next launch.
        if readAny || candidates.isEmpty {
            UserDefaults.standard.set(true, forKey: key)
            saveLibrary()
        }
    }

    private func saveCover(_ data: Data?, bookID: Book.ID) -> String? {
        guard let data, !data.isEmpty else { return nil }
        let folder = audioRootURL.appendingPathComponent(bookID.uuidString)
        let url = folder.appendingPathComponent("cover")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url.path
        } catch {
            return nil // a book without its cover is still a book
        }
    }

    /// False when the book was not added. `importError` then says why; it is also set when the book
    /// was added but something in it could not be read.
    @discardableResult
    func importBook(from url: URL) async -> Bool {
        isImporting = true
        importError = nil
        defer { isImporting = false }

        do {
            let imported = try await Task.detached(priority: .userInitiated) {
                try BookImportService().importBook(from: url)
            }.value
            // The library has to be there first: a book already in it would come in twice.
            await loadPersistedLibraryIfNeeded()
            while isLoading { try await Task.sleep(for: .milliseconds(50)) }
            if books.contains(where: { $0.title == imported.title && $0.author == imported.author }) {
                throw BookImportError.alreadyInLibrary(imported.title)
            }
            let id = UUID()
            let book = Book(
                id: id,
                title: imported.title,
                author: imported.author,
                chapterCount: imported.chapters.count,
                duration: 0,
                status: .imported,
                progress: 0,
                addedAt: .now,
                sourcePath: imported.sourceURL.path,
                chapters: imported.chapters,
                coverPath: saveCover(imported.coverData, bookID: id)
            )
            books.insert(book, at: 0)
            selectedBookID = book.id
            importError = imported.warning
            saveLibrary()
            return true
        } catch {
            importError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func convertSelectedBook(configuration: TTSConfiguration) -> Task<Void, Never>? {
        guard let selectedBookID else { return nil }
        return convert(bookIDs: [selectedBookID], configuration: configuration)
    }

    /// Adds books to the conversion queue and starts it if it is idle. Books are converted one
    /// after another; one that fails is left marked and the queue moves on.
    @discardableResult
    func convert(bookIDs: [Book.ID], configuration: TTSConfiguration) -> Task<Void, Never>? {
        let waiting = bookIDs.filter { id in books.first { $0.id == id }.map(canConvert) == true }
        guard !waiting.isEmpty else { return conversionTask }
        conversionQueue.append(contentsOf: waiting)
        queueConfiguration = configuration // the voice chosen last reads everything still waiting
        conversionError = nil
        if let conversionTask { return conversionTask }

        conversionGeneration += 1
        let generation = conversionGeneration
        // A long queue is meant to be left running: keep the Mac from idle-sleeping under it.
        keepAwake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Converting books to audio")
        conversionTask = Task { [weak self] in
            // A cancelled run winding down must not touch the queue of the run started after it.
            while let self, !Task.isCancelled, generation == self.conversionGeneration,
                  let next = self.conversionQueue.first, let configuration = self.queueConfiguration {
                self.conversionQueue.removeFirst()
                self.convertingBookID = next
                await self.convertBook(id: next, configuration: configuration)
            }
            guard let self, generation == self.conversionGeneration else { return }
            self.conversionTask = nil
            self.convertingBookID = nil
            self.endKeepAwake()
        }
        return conversionTask
    }

    private func endKeepAwake() {
        if let keepAwake { ProcessInfo.processInfo.endActivity(keepAwake) }
        keepAwake = nil
    }

    /// Stops the book being converted and empties the queue. Finished chapters are kept.
    func cancelConversion() {
        let bookID = convertingBookID
        conversionTask?.cancel()
        conversionTask = nil
        convertingBookID = nil
        conversionQueue = []
        regenerating = []
        conversionGeneration += 1
        endKeepAwake()

        guard let bookID, let bookIndex = books.firstIndex(where: { $0.id == bookID }) else {
            return
        }

        markConversionCancelled(forBookAt: bookIndex)
    }

    /// Voices the whole book again. Each chapter keeps its old audio until the new one is ready,
    /// so a voice that does not work, or [stop], costs nothing.
    @discardableResult
    func regenerateSelectedBook(configuration: TTSConfiguration) -> Task<Void, Never>? {
        guard
            conversionTask == nil,
            let selectedBookID,
            let bookIndex = books.firstIndex(where: { $0.id == selectedBookID })
        else {
            return nil
        }

        regenerating.formUnion(books[bookIndex].chapters.filter(\.isReady).map(\.id))
        return convertSelectedBook(configuration: configuration)
    }

    /// Removes the book and its generated audio. The imported source file is never touched.
    /// Not while the book is being voiced or waits for it: new audio would go on arriving.
    func canDeleteAudio(_ book: Book) -> Bool {
        convertingBookID != book.id && !conversionQueue.contains(book.id) && book.chapters.contains { $0.audioPath != nil }
    }

    /// Bytes the book's audio takes on the disk.
    func audioSize(_ book: Book) -> Int {
        book.chapters.compactMap(\.audioPath).reduce(0) { total, path in
            total + ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0)
        }
    }

    /// Deletes what was voiced and keeps the book, as if it had just been added.
    func deleteAudio(bookID: Book.ID) {
        guard let bookIndex = books.firstIndex(where: { $0.id == bookID }), canDeleteAudio(books[bookIndex]) else { return }
        for index in books[bookIndex].chapters.indices {
            removeGeneratedFiles(for: books[bookIndex].chapters[index])
            regenerating.remove(books[bookIndex].chapters[index].id)
            books[bookIndex].chapters[index].status = .pending
            books[bookIndex].chapters[index].audioPath = nil
            books[bookIndex].chapters[index].timingPath = nil
            books[bookIndex].chapters[index].audioDuration = nil
            books[bookIndex].chapters[index].resumePosition = nil // times in this audio mean nothing in the next
            books[bookIndex].chapters[index].lastError = nil
        }
        books[bookIndex].lastChapterID = nil
        books[bookIndex].lastPlayedAt = nil
        updateDerivedFields(at: bookIndex)
        saveLibrary()
    }

    func removeBook(id: Book.ID) {
        guard let bookIndex = books.firstIndex(where: { $0.id == id }) else { return }

        conversionQueue.removeAll { $0 == id }
        if convertingBookID == id {
            // Only this book stops; the ones waiting behind it carry on.
            let waiting = conversionQueue
            cancelConversion()
            if let queueConfiguration { convert(bookIDs: waiting, configuration: queueConfiguration) }
        }

        let book = books.remove(at: bookIndex)
        for chapter in book.chapters {
            removeGeneratedFiles(for: chapter)
        }
        try? FileManager.default.removeItem(at: audioRootURL.appendingPathComponent(id.uuidString))

        if selectedBookID == id {
            selectedBookID = books.first?.id
        }
        saveLibrary()
    }

    /// `force` writes it now (pause, quit); otherwise only every 10 s of playback.
    func updatePlaybackPosition(bookID: Book.ID, chapterID: Chapter.ID, position: TimeInterval, force: Bool = false) {
        guard
            let bookIndex = books.firstIndex(where: { $0.id == bookID }),
            let chapterIndex = books[bookIndex].chapters.firstIndex(where: { $0.id == chapterID })
        else {
            return
        }

        // Each save writes the whole book with its text, up to several MB: often enough to lose
        // little in a crash, not at every tick.
        let previous = books[bookIndex].chapters[chapterIndex].resumePosition ?? 0
        guard force || position <= 0 || abs(position - previous) >= 10 else { return }
        books[bookIndex].chapters[chapterIndex].resumePosition = max(position, 0)
        books[bookIndex].lastPlayedAt = .now
        books[bookIndex].lastChapterID = chapterID
        saveLibrary()
    }

    private func convertBook(id bookID: Book.ID, configuration: TTSConfiguration) async {
        guard let initialBookIndex = books.firstIndex(where: { $0.id == bookID }) else { return }

        books[initialBookIndex].status = .queued
        updateBookProgress(at: initialBookIndex)
        saveLibrary()

        var attempted: Set<Chapter.ID> = []
        var failures: [String] = []
        var failuresInARow = 0

        // Three failures in a row are the voice's fault, not the chapters'.
        while !Task.isCancelled, failuresInARow < 3,
              var bookIndex = books.firstIndex(where: { $0.id == bookID }),
              var chapterIndex = nextConvertibleChapterIndex(forBookAt: bookIndex, excluding: attempted)
        {
            let chapter = books[bookIndex].chapters[chapterIndex]
            let isVoicedAgain = regenerating.contains(chapter.id)
            attempted.insert(chapter.id)

            books[bookIndex].status = .converting
            books[bookIndex].chapters[chapterIndex].status = .converting
            books[bookIndex].chapters[chapterIndex].lastError = nil
            updateBookProgress(at: bookIndex)
            saveLibrary()

            var temporaryURL: URL?
            // Voicing takes minutes, and an import or a removal meanwhile moves the book in the list:
            // after waiting, find it again rather than trust the old place.
            func current() -> (book: Int, chapter: Int)? {
                guard let b = books.firstIndex(where: { $0.id == bookID }),
                      let c = books[b].chapters.firstIndex(where: { $0.id == chapter.id }) else { return nil }
                return (b, c)
            }
            func removeTemporaryFiles() {
                guard let temporaryURL else { return }
                try? FileManager.default.removeItem(at: temporaryURL)
                try? FileManager.default.removeItem(at: TimingSegment.sidecarURL(for: temporaryURL))
            }

            do {
                let finalURL = try chapterAudioURL(
                    bookID: bookID,
                    chapter: chapter,
                    fileExtension: configuration.outputFileExtension
                )
                var segments: [TimingSegment] = []
                // Audio already there without the library knowing: voiced just before a crash.
                if isVoicedAgain || !FileManager.default.fileExists(atPath: finalURL.path) {
                    let newURL = finalURL
                        .deletingLastPathComponent()
                        // Unique, so a run cancelled a moment ago never deletes the file of the one after it.
                        .appendingPathComponent(".tmp-\(UUID().uuidString)-\(finalURL.lastPathComponent)") // keeps the real extension
                    temporaryURL = newURL
                    let synthesizedURL = try await ttsService.synthesize(
                        chapterText: chapter.text,
                        configuration: configuration,
                        to: newURL
                    )

                    // Cancelled: cancelConversion has already put the chapters back, and a new run may own them now.
                    guard !Task.isCancelled, let now = current() else {
                        removeTemporaryFiles()
                        return
                    }
                    (bookIndex, chapterIndex) = now
                    segments = TimingSegment.takeSidecar(for: synthesizedURL)
                    try moveAtomically(from: synthesizedURL, to: finalURL)
                }

                books[bookIndex].chapters[chapterIndex].audioPath = finalURL.path
                books[bookIndex].chapters[chapterIndex].timingPath = nil // the old timing is for the old audio
                let duration = Self.audioDuration(at: finalURL)
                books[bookIndex].chapters[chapterIndex].audioDuration = duration
                let timingURL = try writeTimingFile(bookID: bookID, chapter: chapter, duration: duration, segments: segments)
                books[bookIndex].chapters[chapterIndex].timingPath = timingURL.path
                for (old, new) in [(chapter.audioPath, finalURL), (chapter.timingPath, timingURL)] where old != new.path {
                    if let old { try? FileManager.default.removeItem(atPath: old) }
                }
                if isVoicedAgain { books[bookIndex].chapters[chapterIndex].resumePosition = nil }
                regenerating.remove(chapter.id)
                books[bookIndex].chapters[chapterIndex].status = .ready
                failuresInARow = 0
            } catch {
                removeTemporaryFiles()
                guard !Task.isCancelled, !(error is CancellationError), let now = current() else { return }
                (bookIndex, chapterIndex) = now
                regenerating.remove(chapter.id)
                // A chapter that was being voiced again falls back on the audio it had.
                books[bookIndex].chapters[chapterIndex].status = hasAudioFile(books[bookIndex].chapters[chapterIndex]) ? .ready : .failed
                books[bookIndex].chapters[chapterIndex].lastError = error.localizedDescription
                failures.append(error.localizedDescription)
                failuresInARow = (error as? TTSError)?.isSetupProblem == true ? 3 : failuresInARow + 1
            }
            updateDerivedFields(at: bookIndex)
            saveLibrary()
        }

        guard !Task.isCancelled, let bookIndex = books.firstIndex(where: { $0.id == bookID }) else { return }
        regenerating.subtract(books[bookIndex].chapters.map(\.id))
        updateDerivedFields(at: bookIndex)
        if let first = failures.first {
            conversionError = failures.count == 1 ? first : "\(failures.count) chapters could not be voiced. \(first)"
        }
        saveLibrary()
    }

    /// Chapters never tried come first, so one that always fails does not hold up the rest.
    private func nextConvertibleChapterIndex(forBookAt bookIndex: Int, excluding attempted: Set<Chapter.ID>) -> Int? {
        let chapters = books[bookIndex].chapters
        let waiting = chapters.indices.filter {
            !attempted.contains(chapters[$0].id) && (!chapters[$0].isReady || regenerating.contains(chapters[$0].id))
        }
        return waiting.first { chapters[$0].status != .failed } ?? waiting.first
    }

    private func updateDerivedFields(at bookIndex: Int) {
        Self.updateDerivedFields(of: &books[bookIndex])
        updateBookProgress(at: bookIndex)
    }

    /// The book's status, progress and length, from its chapters.
    nonisolated private static func updateDerivedFields(of book: inout Book) {
        let ready = book.playableChapters
        book.chapterCount = book.chapters.count
        book.duration = ready.compactMap(\.audioDuration).reduce(0, +)
        book.progress = book.chapters.isEmpty ? 0 : Double(ready.count) / Double(book.chapters.count)

        if book.chapters.isEmpty {
            book.status = .imported
        } else if ready.count == book.chapters.count {
            book.status = .ready
        } else if book.chapters.contains(where: { $0.status == .failed }) {
            book.status = .failed
        } else if book.chapters.contains(where: { $0.status == .converting }) {
            book.status = .converting
        } else {
            book.status = ready.isEmpty ? .imported : .queued
        }
    }

    private func updateBookProgress(at bookIndex: Int) {
        let chapters = books[bookIndex].chapters
        guard !chapters.isEmpty else {
            books[bookIndex].progress = 0
            return
        }

        books[bookIndex].progress = Double(voicedCount(books[bookIndex])) / Double(chapters.count)
    }

    private func markConversionCancelled(forBookAt bookIndex: Int) {
        for chapterIndex in books[bookIndex].chapters.indices where books[bookIndex].chapters[chapterIndex].status == .converting {
            // Being voiced again: the audio it had is still there.
            books[bookIndex].chapters[chapterIndex].status = hasAudioFile(books[bookIndex].chapters[chapterIndex]) ? .ready : .pending
        }
        updateDerivedFields(at: bookIndex)
        saveLibrary()
    }

    /// The books as the disk has them now: files that have moved are found, chapters whose audio is
    /// gone are to be voiced again. Reads every new audio file, so it is kept off the main actor.
    nonisolated private static func repaired(_ books: [Book], audioRootURL: URL) -> [Book] {
        books.map { book in
            var book = book
            // Paths are absolute: after a move to another Mac or account the file is still in the
            // book's folder, under its name.
            func existing(_ path: String?) -> String? {
                guard let path else { return nil }
                let moved = audioRootURL.appendingPathComponent(book.id.uuidString)
                    .appendingPathComponent((path as NSString).lastPathComponent).path
                return [path, moved].first { FileManager.default.fileExists(atPath: $0) }
            }
            book.coverPath = existing(book.coverPath) ?? book.coverPath

            for index in book.chapters.indices {
                var chapter = book.chapters[index]
                let wasReady = chapter.status == .ready
                chapter.audioPath = existing(chapter.audioPath)
                chapter.timingPath = chapter.audioPath == nil ? nil : existing(chapter.timingPath)
                if let audioPath = chapter.audioPath {
                    chapter.audioDuration = chapter.audioDuration ?? audioDuration(at: URL(fileURLWithPath: audioPath))
                    if chapter.status == .converting { chapter.status = .ready } // quit while it was being voiced again
                } else {
                    // The position stays: it is still the listener's place once there is audio again.
                    chapter.audioDuration = nil
                    chapter.status = chapter.status == .failed ? .failed : .pending
                    if wasReady { chapter.lastError = "Generated audio file is missing. Convert this chapter again." }
                }
                book.chapters[index] = chapter
            }

            updateDerivedFields(of: &book)
            return book
        }
    }

    private func hasAudioFile(_ chapter: Chapter) -> Bool {
        chapter.audioPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
    }

    private func removeGeneratedFiles(for chapter: Chapter) {
        if let audioPath = chapter.audioPath {
            try? FileManager.default.removeItem(atPath: audioPath)
        }
        if let timingPath = chapter.timingPath {
            try? FileManager.default.removeItem(atPath: timingPath)
        }
    }

    private func chapterAudioURL(bookID: Book.ID, chapter: Chapter, fileExtension: String) throws -> URL {
        let baseURL = audioRootURL.appendingPathComponent(bookID.uuidString)
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)

        let filename = String(format: "%03d-%@.%@", chapter.index, safeFileName(chapter.title), fileExtension)
        return baseURL.appendingPathComponent(filename)
    }

    private func chapterTimingURL(bookID: Book.ID, chapter: Chapter) throws -> URL {
        let baseURL = audioRootURL.appendingPathComponent(bookID.uuidString)
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)

        let filename = String(format: "%03d-%@.timing.json", chapter.index, safeFileName(chapter.title))
        return baseURL.appendingPathComponent(filename)
    }

    private func safeFileName(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let scalars = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let name = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "chapter" : String(name.prefix(80))
    }

    private func moveAtomically(from sourceURL: URL, to destinationURL: URL) throws {
        let directory = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let replacementURL = directory.appendingPathComponent(".\(destinationURL.lastPathComponent).ready")
        try? FileManager.default.removeItem(at: replacementURL)
        try FileManager.default.moveItem(at: sourceURL, to: replacementURL)
        try? FileManager.default.removeItem(at: destinationURL)
        try FileManager.default.moveItem(at: replacementURL, to: destinationURL)
    }

    private func writeTimingFile(
        bookID: Book.ID,
        chapter: Chapter,
        duration: TimeInterval,
        segments: [TimingSegment]
    ) throws -> URL {
        let timingURL = try chapterTimingURL(bookID: bookID, chapter: chapter)
        let timing = ChapterTimingBuilder.build(
            text: chapter.text,
            duration: duration,
            segments: segments
        )
        let data = try JSONEncoder.listrTiming.encode(timing)
        try data.write(to: timingURL, options: .atomic)
        return timingURL
    }

    nonisolated private static func audioDuration(at url: URL) -> TimeInterval {
        guard let audioFile = try? AVAudioFile(forReading: url), audioFile.processingFormat.sampleRate > 0 else {
            return 0
        }
        return TimeInterval(audioFile.length) / audioFile.processingFormat.sampleRate
    }

    private static func defaultAudioRootURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ListrDesktop")
            .appendingPathComponent("Audio")
    }

    private func saveLibrary() {
        guard let persistence, canSave else { return }
        // One write at a time, and changes made meanwhile go out together in the next one,
        // so a burst of changes costs two writes, not one per change.
        guard saveTask == nil else { needsSave = true; return }
        let snapshot = PersistedLibrary(books: books, selectedBookID: selectedBookID)
        saveTask = Task {
            let failure: String? = await Task.detached(priority: .utility) {
                do { try persistence.save(snapshot) } catch { return error.localizedDescription }
                return nil
            }.value
            saveTask = nil
            if let failure, !hasReportedSaveFailure { // said once, not after every retry
                persistenceError = "The library could not be saved. \(failure)"
            }
            hasReportedSaveFailure = failure != nil
            if needsSave {
                needsSave = false
                saveLibrary()
            }
        }
    }

    /// Stops the voice's process, which would otherwise run on without the app, and writes the
    /// library right away.
    func prepareToQuit() {
        if isConverting { cancelConversion() }
        guard canSave else { return }
        try? persistence?.save(PersistedLibrary(books: books, selectedBookID: selectedBookID))
    }

    @MainActor static let preview = LibraryStore(
        books: [
            Book(id: UUID(), title: "Master and Margarita", author: "Mikhail Bulgakov", chapterCount: 32, duration: 39_600, status: .ready, progress: 1, addedAt: .now.addingTimeInterval(-86_400)),
            Book(id: UUID(), title: "Roadside Picnic", author: "Arkady and Boris Strugatsky", chapterCount: 12, duration: 14_400, status: .converting, progress: 0.62, addedAt: .now.addingTimeInterval(-7_200)),
            Book(id: UUID(), title: "Notes from Underground", author: "Fyodor Dostoevsky", chapterCount: 9, duration: 0, status: .imported, progress: 0, addedAt: .now.addingTimeInterval(-1_200))
        ],
        persistence: nil
    )
}

private extension JSONEncoder {
    static var listrTiming: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
