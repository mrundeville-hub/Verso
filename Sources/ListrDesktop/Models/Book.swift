import Foundation

struct Book: Identifiable, Hashable, Sendable, Codable {
    enum Status: String, Hashable, Sendable, Codable {
        case imported = "Imported"
        case queued = "Queued"
        case converting = "Converting"
        case ready = "Ready"
        case failed = "Needs attention"
    }

    let id: UUID
    var title: String
    var author: String
    var chapterCount: Int
    var duration: TimeInterval
    var status: Status
    var progress: Double
    var addedAt: Date
    var sourcePath: String? = nil
    var chapters: [Chapter] = []
    /// The book's own cover image, copied out of the file at import. Nil: a generated cover is drawn.
    var coverPath: String? = nil
    var lastPlayedAt: Date? = nil
    /// The chapter listened to last, so going back to an earlier one is remembered.
    var lastChapterID: Chapter.ID? = nil

    var playableChapters: [Chapter] {
        chapters.filter(\.isReady)
    }

    /// Where "Play" should start: the chapter listened to last, else the last one left mid-way
    /// (libraries saved before lastChapterID), else the first playable one.
    var resumeChapter: Chapter? {
        let playable = playableChapters
        return playable.first { $0.id == lastChapterID }
            ?? playable.last { ($0.resumePosition ?? 0) > 0 } ?? playable.first
    }

    /// What is left from the place listened to last to the end of what is voiced. Nil before any listening.
    var timeLeft: TimeInterval? {
        guard lastPlayedAt != nil || chapters.contains(where: { ($0.resumePosition ?? 0) > 0 }) else { return nil }
        let playable = playableChapters
        guard let current = resumeChapter, let index = playable.firstIndex(where: { $0.id == current.id }) else { return nil }
        let ahead = playable[index...].reduce(0) { $0 + ($1.audioDuration ?? 0) }
        return max(ahead - (current.resumePosition ?? 0), 0)
    }

    func chapter(after chapterID: Chapter.ID) -> Chapter? {
        let playable = playableChapters
        guard let index = playable.firstIndex(where: { $0.id == chapterID }), index + 1 < playable.count else {
            return nil
        }
        return playable[index + 1]
    }

    func chapter(before chapterID: Chapter.ID) -> Chapter? {
        let playable = playableChapters
        guard let index = playable.firstIndex(where: { $0.id == chapterID }), index > 0 else { return nil }
        return playable[index - 1]
    }
}
