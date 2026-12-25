import Foundation
import ZIPFoundation

enum BookImportError: LocalizedError {
    case unsupportedFormat(String)
    case unreadableFile
    case emptyBook
    case invalidEPUB(String)
    case copyProtected
    case zipWithoutBook
    case alreadyInLibrary(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext): "Unsupported book format: \(ext)"
        case .unreadableFile: "The selected file could not be read."
        case .emptyBook: "No readable chapters were found in this book."
        case .invalidEPUB(let reason): "Invalid EPUB: \(reason)"
        case .copyProtected: "This book is copy-protected (DRM), so its text cannot be read."
        case .zipWithoutBook: "This archive has no FB2 book inside."
        case .alreadyInLibrary(let title): "“\(title)” is already in the library."
        }
    }
}

struct ImportedBook: Sendable {
    var title: String
    var author: String
    var format: BookFormat
    var chapters: [Chapter]
    var sourceURL: URL
    /// The cover image file as it sits in the book (JPEG or PNG), if the book has one.
    var coverData: Data? = nil
    /// What the reader should know about a book that came in incomplete.
    var warning: String? = nil
}

struct BookImportService: Sendable {
    func importBook(from url: URL) throws -> ImportedBook {
        guard let format = BookFormat.detect(from: url) else {
            throw BookImportError.unsupportedFormat(url.pathExtension)
        }

        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }

        var book = switch format {
        case .fb2: try FB2BookParser().parse(url: url)
        case .epub: try EPUBBookParser().parse(url: url)
        case .plainText: try PlainTextBookParser().parse(url: url)
        }
        book.chapters = ChapterSplitter.cuttingLongChapters(book.chapters)
        return book
    }
}

private struct PlainTextBookParser {
    func parse(url: URL) throws -> ImportedBook {
        // Russian .txt books are as often Windows-1251 as UTF-8.
        guard let text = TextCleaner.decodeHTML(try Data(contentsOf: url)) else {
            throw BookImportError.unreadableFile
        }
        let chapters = ChapterSplitter.split(TextCleaner.plainTextParagraphs(text))
        guard !chapters.isEmpty else { throw BookImportError.emptyBook }

        return ImportedBook(
            title: url.deletingPathExtension().lastPathComponent,
            author: "Unknown author",
            format: .plainText,
            chapters: chapters,
            sourceURL: url
        )
    }
}

private struct FB2BookParser {
    func parse(url: URL) throws -> ImportedBook {
        var data = try Data(contentsOf: url)
        var fallbackTitle = url.deletingPathExtension().lastPathComponent
        if data.starts(with: [0x50, 0x4B]) { // "PK": a zipped book (.fb2.zip, .fbz)
            let archive = try Archive(url: url, accessMode: .read)
            guard let entry = archive.first(where: { $0.path.lowercased().hasSuffix(".fb2") }) else {
                throw BookImportError.zipWithoutBook
            }
            data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            fallbackTitle = URL(fileURLWithPath: entry.path).deletingPathExtension().lastPathComponent
        }
        let (delegate, error) = parseXML(data) { FB2XMLDelegate(fallbackTitle: fallbackTitle) }
        if let error { throw error }

        let chapters = delegate.chapters.isEmpty
            ? ChapterSplitter.split(TextCleaner.paragraphs(delegate.fullText))
            : delegate.chapters
        guard !chapters.isEmpty else { throw BookImportError.emptyBook }

        return ImportedBook(
            title: delegate.title,
            author: delegate.author,
            format: .fb2,
            chapters: chapters,
            sourceURL: url,
            coverData: delegate.coverData
        )
    }
}

/// Many books in the wild use HTML entities (&nbsp;) or a bare "&", which strict XML refuses: those
/// are put right and the file is read once more. `error` is what still stopped it.
private func parseXML<Delegate: XMLParserDelegate>(_ data: Data, _ makeDelegate: () -> Delegate) -> (delegate: Delegate, error: Error?) {
    func parse(_ data: Data) -> (Delegate, Error?) {
        let delegate = makeDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        return (delegate, parser.parse() ? nil : parser.parserError ?? BookImportError.unreadableFile)
    }
    let first = parse(data)
    guard first.1 != nil, let repaired = TextCleaner.repairingXMLEntities(data) else { return first }
    return parse(repaired)
}

private final class FB2XMLDelegate: NSObject, XMLParserDelegate {
    private let fallbackTitle: String
    private var path: [String] = []
    private var titleBuffer = ""
    /// First, middle and last name of each author.
    private var authors: [[String]] = []
    private var sectionDepth = 0
    private var isInNotesBody = false
    private static let textElements: Set<String> = ["p", "subtitle", "text-author", "v"]
    private var chapterTitle = ""
    private var chapterText = ""
    private var coverID: String?
    private var isInCoverBinary = false
    private var coverBase64 = ""

    var coverData: Data? {
        coverBase64.isEmpty ? nil : Data(base64Encoded: coverBase64, options: .ignoreUnknownCharacters)
    }

    private(set) var title: String
    private(set) var fullText = ""
    private(set) var chapters: [Chapter] = []

    var author: String {
        let names = authors.map { $0.map(TextCleaner.clean).filter { !$0.isEmpty }.joined(separator: " ") }
        return names.contains { !$0.isEmpty } ? TextCleaner.list(names) : "Unknown author"
    }

    init(fallbackTitle: String) {
        self.fallbackTitle = fallbackTitle
        self.title = fallbackTitle
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        path.append(elementName)
        if pathSuffix(["description", "title-info", "author"]) { authors.append(["", "", ""]) }
        if elementName == "body", attributeDict["name"] == "notes" {
            isInNotesBody = true // footnotes are not chapters
        }
        if elementName == "image", coverID == nil, path.contains("coverpage") {
            // <coverpage><image l:href="#cover.jpg"/>: the picture itself is a <binary> at the end of the file.
            coverID = attributeDict.first { $0.key.hasSuffix("href") }.map { String($0.value.drop { $0 == "#" }) }
        }
        if elementName == "binary" {
            isInCoverBinary = coverID != nil && attributeDict["id"] == coverID
        }
        if elementName == "section", isInBody {
            // Every section is its own chapter, so "Part → Chapter" books keep their chapters.
            appendChapter()
            sectionDepth += 1
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if path.last == "binary" {
            if isInCoverBinary { coverBase64 += string }
        } else if pathSuffix(["description", "title-info", "book-title"]) {
            titleBuffer += string
        } else if pathSuffix(["description", "title-info", "author", "first-name"]) {
            authors[authors.count - 1][0] += string
        } else if pathSuffix(["description", "title-info", "author", "middle-name"]) {
            authors[authors.count - 1][1] += string
        } else if pathSuffix(["description", "title-info", "author", "last-name"]) {
            authors[authors.count - 1][2] += string
        } else if sectionDepth > 0, path.contains("title") {
            chapterTitle += string
        } else if shouldCollectBodyText {
            // Text outside any <section> only feeds the fallback split for section-less books.
            // A line break inside a paragraph is only a space; paragraphs end where their element does.
            let line = string.replacingOccurrences(of: "\n", with: " ")
            fullText += line
            if sectionDepth > 0 { chapterText += line }
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "book-title" {
            let cleanedTitle = TextCleaner.clean(titleBuffer)
            if !cleanedTitle.isEmpty { title = cleanedTitle }
        }

        if isInBody, Self.textElements.contains(elementName) {
            // Paragraphs carry no whitespace of their own; without this they fuse together.
            if sectionDepth > 0, path.contains("title") {
                chapterTitle += " "
            } else {
                fullText += "\n"
                if sectionDepth > 0 { chapterText += "\n" }
            }
        }

        if elementName == "section", isInBody {
            appendChapter()
            sectionDepth -= 1
        }
        if elementName == "body" {
            isInNotesBody = false
        }
        _ = path.popLast()
    }

    private var isInBody: Bool {
        path.contains("body") && !isInNotesBody
    }

    private var shouldCollectBodyText: Bool {
        // Any depth, so <emphasis>/<strong> inside a paragraph is kept; <a> is a footnote marker.
        guard isInBody, !path.contains("a") else { return false }
        return path.contains(where: Self.textElements.contains)
    }

    private func pathSuffix(_ suffix: [String]) -> Bool {
        path.suffix(suffix.count).elementsEqual(suffix)
    }

    private func appendChapter() {
        let text = TextCleaner.paragraphs(chapterText)
        let cleanedTitle = TextCleaner.clean(chapterTitle)
        chapterTitle = ""
        chapterText = ""
        guard TextCleaner.isSpeakable(text) else { return }
        chapters.append(Chapter(
            id: UUID(),
            index: chapters.count + 1,
            title: cleanedTitle.isEmpty ? "Chapter \(chapters.count + 1)" : cleanedTitle,
            text: text,
            status: .pending,
            audioPath: nil,
            timingPath: nil
        ))
    }
}

private struct EPUBBookParser {
    func parse(url: URL) throws -> ImportedBook {
        let archive = try Archive(url: url, accessMode: .read)

        let containerData = try data(named: "META-INF/container.xml", in: archive)
        let rootfilePath = try EPUBContainerParser.parse(data: containerData)
        let opfData = try data(named: rootfilePath, in: archive)
        let package = try EPUBPackageParser.parse(data: opfData)
        let basePath = URL(fileURLWithPath: rootfilePath).deletingLastPathComponent().relativePath

        // The book's own table of contents says where chapters start and what they are called.
        // Files it does not mention continue the chapter before them, so a book cut into
        // hundreds of small files still comes out as its real chapters.
        let contents = tableOfContents(of: package, basePath: basePath, in: archive)

        let encrypted = encryptedPaths(in: archive)
        var pages: [(path: String, html: String)] = []
        var missing: [String] = []
        for itemID in package.spineIDs {
            guard let href = package.manifest[itemID] else { continue }
            let path = normalizedEPUBPath(basePath: basePath, href: href)
            guard !encrypted.contains(path.lowercased()) else { throw BookImportError.copyProtected }
            guard let data = try? data(named: path, in: archive), let html = TextCleaner.decodeHTML(data) else {
                missing.append(path)
                continue
            }
            pages.append((path, html))
        }
        let listedPages = pages.filter { contents[$0.path] != nil }.count

        var files: [(path: String, title: String?, html: String, text: String)] = []
        for page in pages {
            for piece in pieces(of: page.html, entries: contents[page.path] ?? [], isWholeBook: listedPages == 1) {
                let text = TextCleaner.htmlToText(piece.html)
                guard TextCleaner.isSpeakable(text) else { continue }
                files.append((page.path, piece.title, piece.html, text))
            }
        }
        let usesContents = files.filter { $0.title != nil }.count >= 2

        // Some books keep every footnote as its own tiny numbered file at the end, each listed
        // in the contents ("1", "2", … "1467"). Those are notes, not chapters to read aloud.
        // The tail is cut where it becomes at least nine tenths such files, if it is a small part of
        // the text or the chapters refer to it: numbered psalms or poems are the book itself, and
        // only a contents page refers to them.
        if usesContents {
            let isNote = files.map { file in
                guard let title = file.title else { return false }
                return title.allSatisfy(\.isNumber) && file.text.count < 3000
            }
            var notesInTail = 0
            var tailStart = files.count
            for index in files.indices.reversed() {
                if isNote[index] { notesInTail += 1 }
                let tailLength = files.count - index
                if isNote[index], tailLength >= 20, notesInTail * 10 >= tailLength * 9 {
                    tailStart = index
                }
            }
            let notes = Set(files[tailStart...].map { ($0.path as NSString).lastPathComponent })
            let referringPages = files[..<tailStart].filter { file in
                TextCleaner.links(in: file.html).contains { link in
                    let target = String(link.href.prefix { $0 != "#" })
                    return notes.contains(((target.removingPercentEncoding ?? target) as NSString).lastPathComponent)
                }
            }
            func length(_ part: ArraySlice<(path: String, title: String?, html: String, text: String)>) -> Int {
                part.reduce(0) { $0 + $1.text.count }
            }
            if referringPages.count >= 2 || length(files[tailStart...]) * 5 < length(files[...]) {
                files.removeSubrange(tailStart...)
            }
        }

        var chapters: [Chapter] = []
        var runningTitle = ""
        var part = 1
        for file in files {
            let listedTitle = usesContents ? file.title : nil
            let continues = usesContents && listedTitle == nil && !chapters.isEmpty
            if continues, chapters[chapters.count - 1].text.count + file.text.count <= ChapterSplitter.longestChapter {
                chapters[chapters.count - 1].text += "\n" + file.text
                continue
            }

            let title: String
            if continues {
                part += 1
                title = "\(runningTitle) · \(part)" // too long for one audio file: carry on in a new part
            } else {
                title = listedTitle
                    ?? TextCleaner.firstHeading(in: file.html)
                    ?? (usesContents ? "Beginning" : "Chapter \(chapters.count + 1)")
                runningTitle = title
                part = 1
            }
            chapters.append(Chapter(
                id: UUID(),
                index: chapters.count + 1,
                title: title,
                text: file.text,
                status: .pending,
                audioPath: nil,
                timingPath: nil
            ))
        }

        guard !chapters.isEmpty else { throw BookImportError.emptyBook }

        let title = package.title.isEmpty ? url.deletingPathExtension().lastPathComponent : package.title
        return ImportedBook(
            title: title,
            author: package.author.isEmpty ? "Unknown author" : package.author,
            format: .epub,
            chapters: chapters,
            sourceURL: url,
            coverData: package.coverHref.flatMap {
                try? data(named: normalizedEPUBPath(basePath: basePath, href: $0), in: archive)
            },
            warning: missing.isEmpty ? nil
                : "“\(title)” was added, but the file is damaged: \(missing.count) of its \(missing.count + pages.count) parts could not be read, so some text is missing."
        )
    }

    /// A page cut where the contents point inside it, for books that keep many chapters in one file.
    /// Contents that go down to subsections are not followed: pieces must be chapter-sized, unless
    /// the whole book is this one file.
    private func pieces(of html: String, entries: [ContentsEntry], isWholeBook: Bool) -> [(title: String?, html: String)] {
        guard let first = entries.first else { return [(nil, html)] }
        let whole = [(title: Optional(first.title), html: html)]
        guard entries.count > 1, isWholeBook || html.count / entries.count >= 5000 else { return whole }

        var cuts: [(title: String?, start: String.Index)] = [(nil, html.startIndex)]
        for entry in entries {
            guard let fragment = entry.fragment else {
                if cuts.count == 1 { cuts[0].title = entry.title } // past the first cut it is not about the opening
                continue
            }
            let pattern = #"<[^<>]*\b(?:id|name)\s*=\s*["']"# + NSRegularExpression.escapedPattern(for: fragment) + #"["']"#
            guard let start = html.range(of: pattern, options: .regularExpression)?.lowerBound,
                  start > cuts[cuts.count - 1].start else { continue }
            cuts.append((entry.title, start))
        }
        guard cuts.count > 2 else { return whole }
        return cuts.indices.map { index in
            let end = index + 1 < cuts.count ? cuts[index + 1].start : html.endIndex
            return (cuts[index].title, String(html[cuts[index].start..<end]))
        }
    }

    private struct ContentsEntry {
        var title: String
        /// The `#anchor` inside the file; nil when the entry points at the file itself.
        var fragment: String?
    }

    /// Contents entries by file path, in order, from the NCX (EPUB 2) or the nav document (EPUB 3).
    private func tableOfContents(of package: EPUBPackage, basePath: String, in archive: Archive) -> [String: [ContentsEntry]] {
        var contents: [String: [ContentsEntry]] = [:]
        func add(_ entries: [(href: String, title: String)], listedIn contentsPath: String) {
            let folder = (contentsPath as NSString).deletingLastPathComponent
            for entry in entries where !entry.title.isEmpty {
                let fragment = entry.href.split(separator: "#", maxSplits: 1).dropFirst().first.map(String.init)
                contents[normalizedEPUBPath(basePath: folder, href: entry.href), default: []]
                    .append(ContentsEntry(title: entry.title, fragment: fragment.map { $0.removingPercentEncoding ?? $0 }))
            }
        }

        if let href = package.ncxHref {
            let path = normalizedEPUBPath(basePath: basePath, href: href)
            if let data = try? data(named: path, in: archive) {
                add(EPUBNCXParser.parse(data: data), listedIn: path)
            }
        }
        if contents.isEmpty, let href = package.navHref {
            let path = normalizedEPUBPath(basePath: basePath, href: href)
            if let data = try? data(named: path, in: archive), let html = TextCleaner.decodeHTML(data) {
                add(TextCleaner.links(in: html), listedIn: path)
            }
        }
        return contents
    }

    private func data(named path: String, in archive: Archive) throws -> Data {
        // Some books were packed on systems where "Text/Ch1.xhtml" and "text/ch1.xhtml" are one file.
        guard let entry = archive[path] ?? archive.first(where: { $0.path.lowercased() == path.lowercased() }) else {
            throw BookImportError.invalidEPUB("missing \(path)")
        }
        var data = Data()
        _ = try archive.extract(entry) { chunk in
            data.append(chunk)
        }
        return data
    }

    /// Files encrypted by a store's copy protection. Scrambled fonts are listed there too, in books
    /// that are otherwise open, so what counts is whether the text is on the list.
    private func encryptedPaths(in archive: Archive) -> Set<String> {
        guard let data = try? data(named: "META-INF/encryption.xml", in: archive) else { return [] }
        return Set(parseXML(data) { EPUBEncryptionParser() }.delegate.uris.map { normalizedEPUBPath(basePath: "", href: $0).lowercased() })
    }

    private func normalizedEPUBPath(basePath: String, href: String) -> String {
        let normalizedBase = basePath == "." ? "" : basePath
        let hrefWithoutAnchor = href
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let combined = normalizedBase.isEmpty ? String(hrefWithoutAnchor) : "\(normalizedBase)/\(hrefWithoutAnchor)"
        let decoded = combined.removingPercentEncoding ?? combined
        return normalizePathSegments(decoded)
    }

    private func normalizePathSegments(_ path: String) -> String {
        var result: [String] = []
        for segment in path.split(separator: "/", omittingEmptySubsequences: false).map(String.init) {
            switch segment {
            case "", ".":
                continue
            case "..":
                if !result.isEmpty {
                    result.removeLast()
                }
            default:
                result.append(segment)
            }
        }
        return result.joined(separator: "/")
    }
}

private struct EPUBPackage {
    var title: String
    var author: String
    var manifest: [String: String]
    var spineIDs: [String]
    var coverHref: String?
    var ncxHref: String?
    var navHref: String?
}

private final class EPUBEncryptionParser: NSObject, XMLParserDelegate {
    private(set) var uris: [String] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if localName(elementName) == "CipherReference", let uri = attributeDict["URI"] { uris.append(uri) }
    }
}

/// "opf:item" → "item": a file may give every element its namespace's prefix.
private func localName(_ elementName: String) -> String {
    elementName.split(separator: ":").last.map(String.init) ?? elementName
}

/// EPUB 2 table of contents: <navPoint><navLabel><text>Title</text></navLabel><content src="ch1.xhtml"/>.
private final class EPUBNCXParser: NSObject, XMLParserDelegate {
    private var path: [String] = []
    private var label = ""
    private var entries: [(href: String, title: String)] = []

    static func parse(data: Data) -> [(href: String, title: String)] {
        parseXML(data) { EPUBNCXParser() }.delegate.entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let elementName = localName(elementName)
        path.append(elementName)
        if elementName == "navLabel" {
            label = ""
        } else if elementName == "content", path.contains("navPoint"), let src = attributeDict["src"] {
            entries.append((src, TextCleaner.clean(label)))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if path.last == "text", path.contains("navLabel"), path.contains("navPoint") {
            label += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        _ = path.popLast()
    }
}

private final class EPUBContainerParser: NSObject, XMLParserDelegate {
    private var rootfilePath: String?

    static func parse(data: Data) throws -> String {
        let (delegate, error) = parseXML(data) { EPUBContainerParser() }
        guard error == nil, let rootfilePath = delegate.rootfilePath else {
            throw error ?? BookImportError.invalidEPUB("container has no rootfile")
        }
        return rootfilePath
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if localName(elementName) == "rootfile", rootfilePath == nil {
            rootfilePath = attributeDict["full-path"]
        }
    }
}

private final class EPUBPackageParser: NSObject, XMLParserDelegate {
    private var path: [String] = []
    private var titleBuffer = ""
    private var authors: [String] = []
    private var manifest: [String: String] = [:]
    private var spineIDs: [String] = []
    private var items: [(id: String, href: String, type: String, properties: String)] = []
    private var coverID: String?
    private var ncxID: String?

    private var coverHref: String? {
        func isImage(_ type: String) -> Bool { type.hasPrefix("image/") }
        return items.first { $0.properties.contains("cover-image") }?.href
            ?? coverID.flatMap { id in items.first { $0.id == id && isImage($0.type) }?.href }
            ?? items.first { isImage($0.type) && ($0.id + $0.href).lowercased().contains("cover") }?.href
    }

    static func parse(data: Data) throws -> EPUBPackage {
        let (delegate, error) = parseXML(data) { EPUBPackageParser() }
        if let error { throw error }
        return EPUBPackage(
            title: TextCleaner.clean(delegate.titleBuffer),
            author: TextCleaner.list(delegate.authors),
            manifest: delegate.manifest,
            spineIDs: delegate.spineIDs,
            coverHref: delegate.coverHref,
            ncxHref: delegate.ncxID.flatMap { delegate.manifest[$0] }
                ?? delegate.items.first { $0.type == "application/x-dtbncx+xml" }?.href,
            navHref: delegate.items.first { $0.properties.split(separator: " ").contains("nav") }?.href
        )
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let elementName = localName(elementName)
        path.append(elementName)
        if elementName == "creator" {
            authors.append("")
        } else if elementName == "item", let id = attributeDict["id"], let href = attributeDict["href"] {
            manifest[id] = href
            items.append((id, href, attributeDict["media-type"] ?? "", attributeDict["properties"] ?? ""))
        } else if elementName == "meta", attributeDict["name"] == "cover" {
            coverID = attributeDict["content"]
        } else if elementName == "spine" {
            ncxID = attributeDict["toc"]
        } else if elementName == "itemref", let idref = attributeDict["idref"], attributeDict["linear"] != "no" {
            spineIDs.append(idref)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if path.last == "title" {
            titleBuffer += string
        } else if path.last == "creator" {
            authors[authors.count - 1] += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        _ = path.popLast()
    }
}

private enum ChapterSplitter {
    /// Roughly an hour and a half of speech: past this a chapter is cut into parts.
    static let longestChapter = 80_000

    /// A line that opens a chapter: "Глава 5. Буря", "Часть вторая", "Chapter IV", "# Title", "Эпилог".
    /// Words may follow the number only the way a title does, after a mark or with a capital: "Книга первая
    /// лежала на столе" is a sentence. "Глава первая, в которой…" is a title all the same.
    private static let heading = #"(?i)^(?:#+\s+\S.*|(?:глава|часть|книга|chapter|part|book)\s+(?:\d+|[ivxlcdm]+|(?:перв|втор|трет|четв[её]рт|пят|шест|седьм|восьм|девят|десят|[а-яё]+дцат|сороков)[а-яё]*|one|two|three|four|five|six|seven|eight|nine|ten)(?:-[а-яё]{1,3})?(?![\p{L}\p{N}])(?:\s*[.:)].{0,80}|,?\s+(?:в\s+котор|in\s+which).{0,80}|\s*(?:[-–—]\s*)?(?-i:[^\p{Ll}\s,;–—-]).{0,80})?|(?:пролог|эпилог|предисловие|послесловие|введение|заключение|prologue|epilogue|introduction)[.:]?)$"#

    /// Cuts a text without markup (one paragraph per line) into chapters at its heading lines.
    static func split(_ text: String) -> [Chapter] {
        var parts: [(title: String?, lines: [String])] = [(nil, [])]
        for line in text.components(separatedBy: "\n") {
            if line.count <= 120, line.range(of: heading, options: .regularExpression) != nil {
                parts.append((line.replacingOccurrences(of: #"^#+\s+"#, with: "", options: .regularExpression), []))
            } else {
                parts[parts.count - 1].lines.append(line)
            }
        }
        // A heading with nothing under it is a line of the book's own contents list.
        parts.removeAll { !TextCleaner.isSpeakable($0.lines.joined()) }
        return parts.enumerated().map { index, part in
            Chapter(
                id: UUID(),
                index: index + 1,
                title: part.title ?? (parts.count > 1 ? "Beginning" : "Chapter 1"),
                text: ((part.title.map { [$0] } ?? []) + part.lines).joined(separator: "\n"), // the heading is read aloud too
                status: .pending,
                audioPath: nil,
                timingPath: nil
            )
        }
    }

    /// Chapters past `longestChapter` become "Title", "Title · 2", … cut at the end of a paragraph
    /// or, in a wall of text, of a sentence.
    static func cuttingLongChapters(_ chapters: [Chapter]) -> [Chapter] {
        var result: [Chapter] = []
        for chapter in chapters {
            var rest = Substring(chapter.text)
            var part = 1
            while !rest.isEmpty {
                var end = rest.index(rest.startIndex, offsetBy: longestChapter, limitedBy: rest.endIndex) ?? rest.endIndex
                if end < rest.endIndex {
                    // Only the second half is searched, so a part is never tiny.
                    let half = rest.index(rest.startIndex, offsetBy: longestChapter / 2)
                    end = (rest.range(of: "\n", options: .backwards, range: half..<end)
                        ?? rest.range(of: #"[.!?…]["»”)]*\s"#, options: [.regularExpression], range: rest.index(end, offsetBy: -2000)..<end)
                        ?? rest.range(of: " ", options: .backwards, range: half..<end))?.upperBound ?? end
                }
                var piece = chapter
                if part > 1 {
                    piece = Chapter(id: UUID(), index: 0, title: "\(chapter.title) · \(part)", text: "", status: .pending, audioPath: nil, timingPath: nil)
                }
                piece.text = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
                piece.index = result.count + 1
                result.append(piece)
                rest = rest[end...]
                part += 1
            }
        }
        return result
    }
}

private enum TextCleaner {
    static func decodeHTML(_ data: Data) -> String? {
        if let declaredEncoding = declaredHTMLEncoding(in: data),
           let decoded = String(data: data, encoding: declaredEncoding) {
            return decoded
        }

        // UTF-16 only with a BOM: without one it "decodes" any even-length CP1251 file into garbage.
        let hasUTF16BOM = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        return String(data: data, encoding: .utf8)
            ?? (hasUTF16BOM ? String(data: data, encoding: .utf16) : nil)
            ?? damagedUTF8(data)
            ?? String(data: data, encoding: .windowsCP1251)
            ?? String(data: data, encoding: .isoLatin1)
    }

    /// UTF-8 with a few bad bytes, without them; nil when the text is in another encoding, where
    /// hardly any letter makes valid UTF-8.
    private static func damagedUTF8(_ data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        let bad = text.unicodeScalars.count { $0 == "\u{FFFD}" }
        let good = text.unicodeScalars.count { $0.value > 127 } - bad
        return good > bad * 20 ? text.replacingOccurrences(of: "\u{FFFD}", with: "") : nil
    }

    /// "A, B" from the names in a book's file, each once.
    static func list(_ names: [String]) -> String {
        var seen: Set<String> = []
        return names.map(clean).filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ", ")
    }

    static func clean(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text with each line cleaned and kept as a paragraph of its own; empty lines are dropped.
    static func paragraphs(_ value: String) -> String {
        value.components(separatedBy: .newlines).map(clean).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Paragraphs of a .txt book. Files wrapped at a fixed width have a line break inside every
    /// paragraph, and only a blank or an indented line starts a new one.
    static func plainTextParagraphs(_ value: String) -> String {
        let lines = value.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        let filled = lines.filter { !$0.allSatisfy(\.isWhitespace) }
        func startsIndented(_ line: String) -> Bool { line.hasPrefix("  ") || line.hasPrefix("\t") }
        let indented = filled.filter(startsIndented).count
        let isWrapped = filled.allSatisfy { $0.count <= 100 }
            && filled.filter { $0.count >= 50 }.count * 2 > filled.count
            && (filled.count < lines.count || (indented > 0 && indented < filled.count))
        guard isWrapped else { return paragraphs(value) }

        let usesIndent = indented > 0 && indented < filled.count
        var result = ""
        for line in lines {
            if line.allSatisfy(\.isWhitespace) || (usesIndent && startsIndented(line)) { result += "\n" }
            result += " " + line
        }
        return paragraphs(result)
    }

    /// Something a voice can say: "* * *" and empty pages are not chapters.
    static func isSpeakable(_ text: String) -> Bool {
        text.contains { $0.isLetter || $0.isNumber }
    }

    static func htmlToText(_ html: String) -> String {
        // Line breaks in the source are only spaces; the ends of blocks make the paragraphs.
        var value = html.components(separatedBy: .newlines).joined(separator: " ")
        // <head> goes too: its <title> would otherwise be read aloud at the start of every chapter.
        value = value.replacingOccurrences(of: #"(?i)<(head|script|style)\b[\s\S]*?</\1>"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"(?i)</(p|div|section|chapter|h[1-6]|li|tr|blockquote)\s*>|<br\b[^>]*>"#, with: "\n", options: .regularExpression)
        value = value.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        value = decodeEntities(value)
        return paragraphs(value)
    }

    static func firstHeading(in html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"<h[1-3][^>]*>([\s\S]*?)</h[1-3]>"#, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              let titleRange = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let title = clean(htmlToText(String(html[titleRange])))
        return title.isEmpty ? nil : title
    }

    /// Every <a href> with its visible text, in document order: an EPUB 3 nav document's entries.
    static func links(in html: String) -> [(href: String, title: String)] {
        guard let regex = try? NSRegularExpression(
            pattern: #"<a\b[^>]*\bhref\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) else { return [] }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        return regex.matches(in: html, range: range).compactMap { match in
            guard let href = Range(match.range(at: 1), in: html), let text = Range(match.range(at: 2), in: html) else {
                return nil
            }
            return (String(html[href]), clean(htmlToText(String(html[text]))))
        }
    }

    private static let namedEntities: [String: String] = {
        var entities = [
            "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "amp": "&",
            "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”",
            "bdquo": "„", "lsaquo": "‹", "rsaquo": "›", "hellip": "…", "bull": "•", "dagger": "†", "Dagger": "‡",
            "prime": "′", "Prime": "″", "permil": "‰", "trade": "™", "euro": "€", "numero": "№", "minus": "−",
            "ensp": " ", "emsp": " ", "thinsp": " ", "zwnj": "", "zwj": "", "lrm": "", "rlm": "",
            "OElig": "Œ", "oelig": "œ", "Scaron": "Š", "scaron": "š", "Yuml": "Ÿ", "fnof": "ƒ", "circ": "ˆ", "tilde": "˜",
            "larr": "←", "uarr": "↑", "rarr": "→", "darr": "↓", "infin": "∞", "ne": "≠", "le": "≤", "ge": "≥"
        ]
        // Latin-1, in code point order from U+00A0.
        let latin1 = """
            nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr \
            deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest \
            Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml \
            ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig \
            agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml \
            eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml
            """
        for (offset, name) in latin1.split(whereSeparator: \.isWhitespace).enumerated() {
            entities[String(name)] = UnicodeScalar(0xA0 + UInt32(offset)).map(String.init)
        }
        entities["shy"] = "" // a hint where a word may break, not a character to read
        return entities
    }()

    /// XML with HTML's named entities turned into numeric ones and every bare "&" escaped, or nil
    /// when there was nothing to repair. Works on the bytes, so the file keeps its encoding.
    static func repairingXMLEntities(_ data: Data) -> Data? {
        // Latin-1 maps every byte to one character and back; markup is ASCII in all of FB2's encodings but UTF-16.
        guard !data.starts(with: [0xFF, 0xFE]), !data.starts(with: [0xFE, 0xFF]),
              let source = String(data: data, encoding: .isoLatin1),
              let regex = try? NSRegularExpression(pattern: #"&(?!(?:amp|lt|gt|quot|apos|#\d+|#x[0-9A-Fa-f]+);)(?:([A-Za-z][A-Za-z0-9]*);)?"#)
        else { return nil }

        let text = source as NSString
        var repaired = ""
        var position = 0
        for match in regex.matches(in: source, range: NSRange(location: 0, length: text.length)) {
            repaired += text.substring(with: NSRange(location: position, length: match.range.location - position))
            let name = match.range(at: 1)
            if name.location != NSNotFound, let value = namedEntities[text.substring(with: name)] {
                repaired += value.unicodeScalars.map { "&#\($0.value);" }.joined()
            } else {
                repaired += "&amp;" + text.substring(with: match.range).dropFirst()
            }
            position = NSMaxRange(match.range)
        }
        guard position > 0 else { return nil }
        repaired += text.substring(from: position)
        return repaired.data(using: .isoLatin1)
    }

    /// Named, decimal and hex entities in one pass, so "&amp;lt;" stays "&lt;".
    private static func decodeEntities(_ value: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"&(#[xX][0-9A-Fa-f]+|#\d+|[A-Za-z][A-Za-z0-9]*);"#) else {
            return value
        }

        let nsValue = value as NSString
        var result = value
        for match in regex.matches(in: value, range: NSRange(location: 0, length: nsValue.length)).reversed() {
            let name = nsValue.substring(with: match.range(at: 1))
            let replacement: String?
            if name.hasPrefix("#") {
                let isHex = name.dropFirst().lowercased().hasPrefix("x")
                let codePoint = isHex ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst())
                replacement = codePoint.flatMap(UnicodeScalar.init).map(String.init)
            } else {
                replacement = namedEntities[name]
            }
            guard let replacement, let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }

    private static func declaredHTMLEncoding(in data: Data) -> String.Encoding? {
        guard
            let prefix = String(data: data.prefix(4096), encoding: .isoLatin1),
            let regex = try? NSRegularExpression(
                pattern: #"charset\s*=\s*["']?([A-Za-z0-9._-]+)"#,
                options: [.caseInsensitive]
            )
        else {
            return nil
        }

        let range = NSRange(prefix.startIndex..<prefix.endIndex, in: prefix)
        guard
            let match = regex.firstMatch(in: prefix, range: range),
            let encodingRange = Range(match.range(at: 1), in: prefix)
        else {
            return nil
        }

        switch prefix[encodingRange].lowercased() {
        case "utf-8", "utf8":
            return .utf8
        case "utf-16", "utf16":
            return .utf16
        case "windows-1251", "cp1251":
            return .windowsCP1251
        case "iso-8859-1", "latin1":
            return .isoLatin1
        default:
            return nil
        }
    }
}
