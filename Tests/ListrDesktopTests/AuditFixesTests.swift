import AVFoundation
import Foundation
import Testing
@testable import ListrDesktop

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func chapter(_ index: Int, _ text: String = "Text", audio: URL? = nil) -> Chapter {
    Chapter(id: UUID(), index: index, title: "\(index)", text: text, status: audio == nil ? .pending : .ready, audioPath: audio?.path, timingPath: nil)
}

private func book(_ chapters: [Chapter]) -> Book {
    Book(id: UUID(), title: "Book", author: "A", chapterCount: chapters.count, duration: 0, status: .imported, progress: 0, addedAt: .now, chapters: chapters)
}

private func writeSilence(_ seconds: Double, rate: Double = 22_050, to url: URL) throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
    let file = try AVAudioFile(forWriting: url, settings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16
    ])
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate)))
    buffer.frameLength = buffer.frameCapacity
    try file.write(from: buffer)
    file.close()
}

/// Fails on the texts it is told to, writes the text as "audio" otherwise.
@MainActor
private final class PickyTTS: TTSService {
    var refuses: Set<String> = []
    var calls = 0

    func synthesize(chapterText: String, configuration: TTSConfiguration, to outputURL: URL) async throws -> URL {
        calls += 1
        if chapterText == "wait" { try await Task.sleep(for: .seconds(60)) }
        if refuses.contains(chapterText) { throw TTSError.emptyOutput }
        try Data("new".utf8).write(to: outputURL)
        return outputURL
    }
}

@Suite("Voicing keeps going and keeps audio")
@MainActor
struct VoicingFixesTests {
    private let anyVoice = TTSConfiguration(engine: .system)

    @Test("a chapter that cannot be voiced does not hold up the rest")
    func badChapter() async throws {
        let voice = PickyTTS()
        voice.refuses = ["* * *"]
        let store = LibraryStore(books: [book([chapter(1), chapter(2, "* * *"), chapter(3)])], persistence: nil, ttsService: voice, audioRootURL: try folder())

        await store.convertSelectedBook(configuration: anyVoice)?.value

        #expect(store.books[0].chapters.map(\.status) == [.ready, .failed, .ready])
        #expect(store.books[0].status == .failed)
    }

    @Test("three failures in a row stop the book, and the next run starts with the untried chapters")
    func brokenVoice() async throws {
        let voice = PickyTTS()
        voice.refuses = ["bad"]
        let chapters = (1...4).map { chapter($0, "bad") } + [chapter(5)]
        let store = LibraryStore(books: [book(chapters)], persistence: nil, ttsService: voice, audioRootURL: try folder())

        await store.convertSelectedBook(configuration: anyVoice)?.value
        #expect(voice.calls == 3)
        await store.convertSelectedBook(configuration: anyVoice)?.value
        #expect(store.books[0].chapters[4].status == .ready)
    }

    @Test("Regenerate with a voice that is not set up keeps the audio there is")
    func regenerateWithoutVoice() async throws {
        let root = try folder()
        let audio = root.appending(path: "old.m4a")
        try Data("old".utf8).write(to: audio)
        let store = LibraryStore(books: [book([chapter(1, audio: audio), chapter(2, audio: audio)])], persistence: nil, audioRootURL: root)

        await store.regenerateSelectedBook(configuration: TTSConfiguration(engine: .custom))?.value

        #expect(store.conversionError == TTSError.missingCommand.localizedDescription) // said once, not per chapter
        #expect(store.books[0].chapters.allSatisfy { $0.isReady })
        #expect(!store.canConvertSelectedBook)
    }

    @Test("stopping Regenerate halfway leaves every chapter playable")
    func stopRegenerate() async throws {
        let root = try folder()
        let chapters = try (1...3).map { index in
            let audio = root.appending(path: "old\(index).aiff")
            try Data("old".utf8).write(to: audio)
            return chapter(index, index == 2 ? "wait" : "Text", audio: audio)
        }
        let voice = PickyTTS()
        let store = LibraryStore(books: [book(chapters)], persistence: nil, ttsService: voice, audioRootURL: root)

        let run = store.regenerateSelectedBook(configuration: anyVoice)
        for _ in 0..<200 where voice.calls < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(store.voicedCount(store.books[0]) == 1)
        store.cancelConversion()
        await run?.value

        #expect(store.books[0].chapters.allSatisfy { $0.isReady })
        #expect(store.books[0].chapters.map { $0.audioPath == chapters[$0.index - 1].audioPath } == [false, true, true])
        let replaced = try #require(chapters[0].audioPath)
        #expect(!FileManager.default.fileExists(atPath: replaced))
    }

    @Test("uncompressed speech is kept as AAC of the same length, with its timing", arguments: [22_050.0, 24_000, 48_000])
    func compresses(rate: Double) async throws {
        let root = try folder()
        let source = root.appending(path: "source.wav")
        try writeSilence(5, rate: rate, to: source)
        let configuration = TTSConfiguration(
            engine: .custom,
            customCommand: "cp '\(source.path)' {output}; echo '[{\"location\":0,\"length\":4,\"start\":0,\"end\":5}]' > {output}.segments.json # {text_file}"
        )

        let result = try await SystemTTSService().synthesize(chapterText: "Text", configuration: configuration, to: root.appending(path: "chapter.m4a"))

        let duration = try AVAudioPlayer(contentsOf: result).duration
        #expect(abs(duration - 5) < 0.05)
        #expect(TimingSegment.takeSidecar(for: result).first?.end == 5)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        #expect(files == ["chapter.m4a", "source.wav"])
    }

    @Test("a command that writes something other than audio fails instead of making a silent chapter")
    func rejectsNonAudio() async throws {
        let configuration = TTSConfiguration(engine: .custom, customCommand: "cp {text_file} {output}")
        let output = try folder().appending(path: "chapter.m4a")
        do {
            _ = try await SystemTTSService().synthesize(chapterText: "Text", configuration: configuration, to: output)
            Issue.record("should have failed")
        } catch TTSError.unreadableOutput {}
    }

    @Test("stopping ends the whole command, its children too")
    func stopsChildren() async throws {
        let mark = try folder().appending(path: "mark")
        let configuration = TTSConfiguration(engine: .custom, customCommand: "(sleep 1; touch '\(mark.path)'); true # {output}")
        let task = Task { try await SystemTTSService().synthesize(chapterText: "Text", configuration: configuration, to: mark.appendingPathExtension("wav")) }
        try await Task.sleep(for: .milliseconds(400))
        task.cancel()
        _ = await task.result
        try await Task.sleep(for: .milliseconds(1200))

        #expect(!FileManager.default.fileExists(atPath: mark.path))
    }
}

@Suite("Playback at the ends of chapters", .serialized)
@MainActor
struct PlaybackFixesTests {
    /// The player and two short chapters.
    private func player() throws -> (PlaybackStore, LibraryStore, [Chapter]) {
        let root = try folder()
        let chapters = try (1...2).map { index in
            let audio = root.appending(path: "\(index).wav")
            try writeSilence(0.6, to: audio)
            return chapter(index, audio: audio)
        }
        let library = LibraryStore(books: [book(chapters)], persistence: nil, audioRootURL: root)
        let playback = PlaybackStore()
        playback.connect(to: library, speed: { 1 })
        return (playback, library, chapters)
    }

    private func wait(until done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test("after a sleep timer stopped at the end of a chapter, play goes on to the next; a finished book starts over")
    func chapterEnds() async throws {
        guard ProcessInfo.processInfo.environment["CI"] == nil else { return } // needs an audio device
        let (playback, library, chapters) = try player()
        playback.sleepTimer = .endOfChapter
        playback.play(bookID: library.books[0].id, chapter: chapters[0], speed: 1)
        try await wait { playback.sleepTimer == .off }
        #expect(playback.currentChapterID == chapters[0].id)
        #expect(!playback.isPlaying)

        playback.togglePlayPause()
        #expect(playback.currentChapterID == chapters[1].id)
        #expect(playback.isPlaying)
        #expect(library.books[0].chapters[0].resumePosition == 0)

        try await wait { !playback.isPlaying }
        try await Task.sleep(for: .milliseconds(200))
        #expect(playback.elapsed == 0)
        #expect(library.books[0].chapters[1].resumePosition == 0)
    }

    @Test("skipping past the end finishes the chapter, and the next one is read from its top")
    func skipsPastEnd() async throws {
        guard ProcessInfo.processInfo.environment["CI"] == nil else { return } // needs an audio device
        let (playback, library, chapters) = try player()
        library.books[0].chapters[1].resumePosition = 0.5
        playback.play(bookID: library.books[0].id, chapter: chapters[0], speed: 1)
        playback.skip(seconds: 15)
        #expect(playback.progress > 0.8)
        try await wait { playback.currentChapterID == chapters[1].id }

        #expect(playback.currentChapterID == chapters[1].id)
        #expect(playback.elapsed < 0.3)
        playback.stop()
    }

    @Test("a next chapter with no audio yet is waited for, not skipped", arguments: [Chapter.Status.pending, .failed])
    func waitsForNextChapter(status: Chapter.Status) async throws {
        guard ProcessInfo.processInfo.environment["CI"] == nil else { return } // needs an audio device
        let (playback, library, chapters) = try player()
        var third = chapters[1]
        third = Chapter(id: UUID(), index: 3, title: "3", text: "Text", status: .ready, audioPath: third.audioPath, timingPath: nil)
        library.books[0].chapters.append(third)
        library.books[0].chapters[1].status = status
        playback.play(bookID: library.books[0].id, chapter: chapters[0], speed: 1)
        try await wait { playback.playbackError != nil }
        #expect(playback.currentChapterID == chapters[0].id)
        #expect(!playback.isPlaying)
        #expect(playback.progress == 1)

        playback.playbackError = nil
        playback.togglePlayPause() // still not there: says so again, and does not start chapter 1 over
        #expect(playback.playbackError != nil)
        #expect(!playback.isPlaying)

        library.books[0].chapters[1].status = .ready
        playback.togglePlayPause()
        #expect(playback.currentChapterID == chapters[1].id)
        #expect(playback.isPlaying)
        #expect(library.books[0].chapters[0].resumePosition == 0)
        playback.stop()
    }

    @Test("leaving a chapter keeps the exact spot in it")
    func keepsSpot() throws {
        let (playback, library, chapters) = try player()
        playback.play(bookID: library.books[0].id, chapter: chapters[0], speed: 1)
        playback.seek(toTime: 0.3)
        playback.play(bookID: library.books[0].id, chapter: chapters[1], speed: 1)
        playback.stop()

        #expect(abs((library.books[0].chapters[0].resumePosition ?? 0) - 0.3) < 0.05)
        #expect(library.books[0].lastChapterID == chapters[1].id)
    }
    @Test("a chapter left at its end after the sleep timer, by next or by play on the last one, starts over later")
    func sleepAtChapterEnd() async throws {
        guard ProcessInfo.processInfo.environment["CI"] == nil else { return } // needs an audio device
        let (playback, library, chapters) = try player()
        let id = library.books[0].id
        for chapter in chapters {
            playback.sleepTimer = .endOfChapter
            playback.play(bookID: id, chapter: chapter, speed: 1) // the second time round this is [next]
            try await wait { playback.sleepTimer == .off }
            try await Task.sleep(for: .milliseconds(200))
            #expect(playback.progress == 1) // stays at the end, and a quit keeps that
        }
        #expect(library.books[0].chapters[0].resumePosition == 0)

        // Left at the end of a chapter for another book, the first one keeps that it is finished.
        var other = book([chapter(1, audio: URL(fileURLWithPath: try #require(chapters[0].audioPath)))])
        other.title = "Other"
        library.books.append(other)
        playback.sleepTimer = .endOfChapter
        playback.play(bookID: id, chapter: chapters[0], speed: 1)
        try await wait { playback.sleepTimer == .off }
        playback.play(bookID: other.id, chapter: other.chapters[0], speed: 1)
        #expect((library.books[0].chapters[0].resumePosition ?? 0) > 0.5)

        playback.sleepTimer = .endOfChapter
        playback.play(bookID: id, chapter: chapters[1], speed: 1)
        try await wait { playback.sleepTimer == .off }
        playback.togglePlayPause()
        #expect(playback.isPlaying)
        #expect((library.books[0].chapters[1].resumePosition ?? 1) < 0.3)
        playback.stop()
    }
}

@Suite("Voices after the project folder has moved")
struct MovedVoicesTests {
    @Test("saved paths and commands follow it; anything else is left alone")
    func follows() throws {
        let root = try folder()
        let model = root.appending(path: ".tools/piper-voices/irina.onnx")
        try FileManager.default.createDirectory(at: model.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: model)
        #expect(ConversionStore.relocated("/gone/.tools/piper-voices/irina.onnx", to: root) == model.path)
        #expect(ConversionStore.relocated("/gone/.tools/piper-voices/other.onnx", to: root) == "/gone/.tools/piper-voices/other.onnx")
        #expect(ConversionStore.relocated("/usr/local/bin/piper", to: root) == "/usr/local/bin/piper")

        func silero(_ root: String, _ voice: String) -> String {
            "'\(root)/.tools/silero-venv/bin/python' '\(root)/script/silero_tts.py' {text_file} {output} \(voice)"
        }
        let presets = ["baya", "xenia"].map { CommandPreset(id: $0, name: $0, command: silero("/new place", $0), fileExtension: "wav") }
        #expect(CommandPreset.matching(silero("/gone", "xenia"), in: presets)?.id == "xenia")
        #expect(CommandPreset.matching(silero("/gone", "xenia") + " --slow", in: presets) == nil)
        #expect(CommandPreset.matching("", in: presets) == nil)
    }

    @Test("a command written before any voice was chosen stays the voice")
    func keepsCommand() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("say {text_file} {output}", forKey: "conversion.customCommand")
        let store = ConversionStore(defaults: defaults)
        #expect(store.selectedEngine == .custom)
        #expect(store.customCommand == "say {text_file} {output}")
    }
}
