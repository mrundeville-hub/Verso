import AppKit
import Testing
@testable import ListrDesktop

@Suite("Colours taken from a cover")
struct BookPaletteTests {
    private func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }

    private func contrast(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double)) -> Double {
        let (a, b) = (luminance(a), luminance(b))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test("small text reads on every ground, whatever the hue")
    func textIsReadable() {
        let hues: [Double?] = [nil] + (0..<72).map { Double($0) / 72 }
        for hue in hues {
            let palette = BookPalette(hue: hue)
            let accent: BookPalette.Role = hue == nil ? .greyAccent : .accent
            for ground in [BookPalette.Role.ground, .raised] {
                for role in [BookPalette.Role.text, .secondary, .faint, accent] {
                    let ratio = contrast(palette.components(role), palette.components(ground))
                    #expect(ratio >= 4.5, "hue \(hue ?? -1): \(ratio)")
                }
            }
        }
    }

    private func picture(_ fill: CGColor, stamp: CGColor? = nil) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 200, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(fill)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
        if let stamp {
            context.setFillColor(stamp)
            context.fill(CGRect(x: 10, y: 10, width: 25, height: 25))
        }
        return try #require(context.makeImage())
    }

    @Test("a red cover gives red, a white one with a small red stamp stays grey")
    func hueOfCover() throws {
        let red = CGColor(srgbRed: 0.8, green: 0.15, blue: 0.1, alpha: 1), white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let accent = BookPalette(cover: try picture(red)).components(.accent)
        #expect(accent.r > accent.g + 0.2 && accent.r > accent.b + 0.2)
        #expect(BookPalette(cover: try picture(white, stamp: red)) == .neutral)
    }

    @Test("a book without a picture still gets its glass")
    func artWithoutCover() throws {
        let art = try #require(BookArt(BookArt.Source(title: "On The Road", coverPath: nil)))
        #expect(art.clear.width == art.glass.width && art.clear.height == art.glass.height)
    }
}

@Suite("What is said about a book")
@MainActor struct BookStatusTests {
    private let audio: URL

    init() throws {
        audio = FileManager.default.temporaryDirectory.appending(path: "listr-status-\(UUID().uuidString).wav")
        try Data([0]).write(to: audio)
    }

    private func book(_ statuses: [Chapter.Status], listenedTo position: TimeInterval? = nil) -> Book {
        var chapters = statuses.enumerated().map { index, status in
            Chapter(
                id: UUID(), index: index + 1, title: "\(index + 1)", text: "", status: status,
                audioPath: status == .ready ? audio.path : nil, audioDuration: status == .ready ? 3600 : nil
            )
        }
        if let position { chapters[1].resumePosition = position }
        return Book(
            id: UUID(), title: "Book", author: "", chapterCount: chapters.count, duration: 7200, status: .imported,
            progress: 0, addedAt: .now, chapters: chapters, lastPlayedAt: position == nil ? nil : .now,
            lastChapterID: position == nil ? nil : chapters[1].id
        )
    }

    private func store(_ books: [Book]) -> LibraryStore {
        LibraryStore(books: books, persistence: LibraryPersistenceService(
            fileURL: FileManager.default.temporaryDirectory.appending(path: "listr-status-\(UUID().uuidString)/library.json")
        ))
    }

    @Test("a new, a partly voiced and a finished book are told apart")
    func stages() {
        let new = book([.pending, .pending]), partial = book([.ready, .pending]), done = book([.ready, .ready])
        let library = store([new, partial, done])
        #expect(library.stage(of: new) == .unvoiced)
        #expect(library.stage(of: partial) == .playable(isComplete: false))
        #expect(library.stage(of: done) == .playable(isComplete: true))
        #expect(library.statusLine(new) == "")
        #expect(library.statusLine(partial) == "1 of 2 voiced")
        #expect(library.statusLine(done) == "2h 0m")
        #expect(ShelfFilter.ready.matches(library.stage(of: partial)) && !ShelfFilter.unvoiced.matches(library.stage(of: partial)))
    }

    @Test("the time left counts from where listening stopped")
    func timeLeft() {
        #expect(book([.ready, .ready]).timeLeft == nil)
        let started = book([.ready, .ready, .ready], listenedTo: 1800)
        #expect(started.timeLeft == 5400)
        #expect(store([started]).statusLine(started) == "1h 30m left")
    }

    @Test("a chapter that is only a number is called a chapter")
    func label() {
        #expect(book([.pending]).chapters[0].label == "Chapter 1")
    }
}

@Suite("Voices the app is kept out of")
struct LockedVoicesTests {
    @Test("a voices folder that cannot be read is reported, an open or absent one is not")
    func lockedFolder() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "listr-locked-\(UUID().uuidString)")
        let tools = root.appending(path: ".tools")
        try files.createDirectory(at: tools, withIntermediateDirectories: true)
        let suite = "listr-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tools.path)
            try? files.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        #expect(ConversionStore.lockedVoicesFolder(defaults: defaults) == nil)
        defaults.set(root.path, forKey: "tools.projectRoot")
        #expect(ConversionStore.lockedVoicesFolder(defaults: defaults) == nil)
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: tools.path)
        #expect(ConversionStore.lockedVoicesFolder(defaults: defaults) != nil)
        defaults.set(root.path + "/gone", forKey: "tools.projectRoot")
        #expect(ConversionStore.lockedVoicesFolder(defaults: defaults) == nil)
    }
}
