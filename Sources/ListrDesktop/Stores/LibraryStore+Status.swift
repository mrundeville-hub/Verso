import Foundation

/// Where a book stands on the way from file to audio: what its button does and what is said about it.
enum BookStage: Equatable {
    case unvoiced
    /// In the queue, behind other books.
    case waiting
    case voicing(done: Int, of: Int)
    /// Something can be played; `isComplete` when nothing is left to voice.
    case playable(isComplete: Bool)
}

extension LibraryStore {
    func stage(of book: Book) -> BookStage {
        if isConverting, convertingBookID == book.id { return .voicing(done: voicedCount(book), of: book.chapters.count) }
        if conversionQueue.contains(book.id) { return .waiting }
        // By status, without looking for the files: this runs for every book on the shelf.
        let ready = book.chapters.filter { $0.status == .ready }.count
        return ready == 0 ? .unvoiced : .playable(isComplete: ready == book.chapters.count)
    }

    /// The line under a cover. Empty for a book that has only been added: its button says enough.
    func statusLine(_ book: Book) -> String {
        switch stage(of: book) {
        case .voicing(let done, let total): return "Voicing \(done) of \(total)"
        case .waiting: return "Waiting"
        case .unvoiced: return book.status == .failed ? "Needs attention" : ""
        case .playable(isComplete: false):
            return "\(book.chapters.filter { $0.status == .ready }.count) of \(book.chapters.count) voiced"
        case .playable(isComplete: true):
            if let left = book.timeLeft { return left < 60 ? "Finished" : "\(left.listrHours) left" }
            return book.duration.listrHours
        }
    }

    /// Books listened to at least once, the most recent first.
    var startedBooks: [Book] {
        books
            .filter { $0.lastPlayedAt != nil || $0.chapters.contains { ($0.resumePosition ?? 0) > 0 } }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
    }
}

/// The filters above the shelf.
enum ShelfFilter: String, CaseIterable {
    case all = "All", ready = "Ready", voicing = "Voicing", unvoiced = "Not voiced"

    func matches(_ stage: BookStage) -> Bool {
        switch (self, stage) {
        case (.all, _), (.ready, .playable), (.voicing, .voicing), (.voicing, .waiting), (.unvoiced, .unvoiced): true
        default: false
        }
    }
}
