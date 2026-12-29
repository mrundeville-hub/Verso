import AppKit
import SwiftUI

// The chapter set as book pages that fit the view. The page holding the spoken word stays still
// while the highlight runs down it; when the voice moves past its last line the next page fades
// in, so the eye reads each page top to bottom instead of chasing scrolling text.
struct PagedReader: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.palette) private var palette

    let fontSize: CGFloat
    var margin: CGFloat = 48
    /// Where the measure sits when the view is wider than it: centered, or against the leading edge.
    var alignment: HorizontalAlignment = .center

    @State private var pages: [NSRange] = []

    private var font: NSFont { .listrReading(size: fontSize) }
    private var lineSpacing: CGFloat { (fontSize * 0.3).rounded() }

    var body: some View {
        GeometryReader { geo in
            // A readable measure (~65 characters) centered, and never closer than `margin` to an edge.
            let width = max(min(fontSize * 30, geo.size.width - 2 * margin), 120)
            let height = max(geo.size.height - margin - Self.footerHeight, fontSize * 4)
            let index = pageIndex

            VStack(spacing: 0) {
                Text(playbackStore.highlightedPage(pages.indices.contains(index) ? pages[index] : nil, font: font, palette: palette))
                    .lineSpacing(lineSpacing)
                    // No .textSelection: it turns the page into an AppKit text field that is laid
                    // out again on every word, and whose per-word links make each accessibility
                    // query walk the whole page. That alone kept a core busy.
                    .listrSeeksOnWordClick(playbackStore)
                    .frame(width: width, height: height, alignment: .topLeading)
                    .id(index)
                    .transition(.opacity)

                Text(pages.count > 1 ? "Page \(index + 1) of \(pages.count)" : " ")
                    .font(.listr(11))
                    .monospacedDigit()
                    .foregroundStyle(palette.faint)
                    .frame(width: width, height: Self.footerHeight, alignment: .leading)
            }
            .padding(.top, margin)
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
            .animation(.easeInOut(duration: 0.35), value: index)
            .task(id: PageLayout(chapter: playbackStore.currentChapterID, fontSize: fontSize, width: width, height: height)) {
                // Re-paginate once a resize settles, not on every frame of it.
                if !pages.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
                guard !Task.isCancelled else { return }
                // Keep a line spare: SwiftUI may break a line a little differently from TextKit.
                pages = ReaderPages.split(
                    playbackStore.currentText, font: font, lineSpacing: lineSpacing,
                    size: CGSize(width: width, height: height - font.listrLineHeight(lineSpacing))
                )
            }
        }
    }

    private static let footerHeight: CGFloat = 40

    private var pageIndex: Int {
        guard let word = playbackStore.currentWord else { return 0 }
        return pages.lastIndex { $0.location <= word.location } ?? 0
    }
}

private struct PageLayout: Equatable {
    var chapter: Chapter.ID?
    var fontSize: CGFloat
    var width: CGFloat
    var height: CGFloat
}

enum ReaderPages {
    /// Splits `text` into the ranges (UTF-16, like NSRange) that fill one `size` page each.
    /// Blank lines a page would start with are left off it.
    static func split(_ text: String, font: NSFont, lineSpacing: CGFloat, size: CGSize) -> [NSRange] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.lineBreakStrategy = .standard
        let string = text as NSString
        var pages: [NSRange] = []
        var location = 0
        // Each page is laid out from a stretch of text a little longer than itself. One layout for the
        // whole chapter slows down with every page: a long chapter froze the window for seconds.
        var reach = 4000
        while location < string.length {
            let stretch = string.rangeOfComposedCharacterSequences(
                for: NSRange(location: location, length: min(reach, string.length - location))
            )
            let storage = NSTextStorage(string: string.substring(with: stretch), attributes: [.font: font, .paragraphStyle: style])
            let layout = NSLayoutManager()
            storage.addLayoutManager(layout)
            let container = NSTextContainer(size: size)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            var page = layout.characterRange(forGlyphRange: layout.glyphRange(for: container), actualGlyphRange: nil)
            guard page.length > 0 else { break } // too small for even one line
            if page.length == stretch.length, NSMaxRange(stretch) < string.length {
                reach *= 2 // the page has room for more than it was given
                continue
            }
            page.location += location

            var start = page.location
            while start < NSMaxRange(page), CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(string.character(at: start)) ?? " ") {
                start += 1
            }
            if start < NSMaxRange(page) {
                pages.append(NSRange(location: start, length: NSMaxRange(page) - start))
            }
            location = NSMaxRange(page)
        }
        return pages
    }
}

extension NSFont {
    /// Helvetica Neue, the one face of the app.
    static func listrReading(size: CGFloat) -> NSFont {
        NSFont(name: "HelveticaNeue", size: size) ?? .systemFont(ofSize: size)
    }

    func listrLineHeight(_ lineSpacing: CGFloat) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: self) + lineSpacing
    }
}

extension PlaybackStore {
    /// One page of the chapter: what was heard fades, what is coming stays a little
    /// brighter, and the sentence being spoken stands out inside square brackets. Every word
    /// links to its own moment in the audio. `nil` shows the start of the chapter.
    func highlightedPage(_ page: NSRange?, font: NSFont, palette: BookPalette = .neutral) -> AttributedString {
        let source = currentText as NSString
        let start = NSRange(location: 0, length: min(source.length, 1200))
        // Pages cut for the previous chapter linger until this one is paginated: never read past its text.
        var page = NSIntersectionRange(page ?? start, NSRange(location: 0, length: source.length))
        if page.length == 0 { page = start }
        guard let word = currentWord, word.location < source.length else {
            return segment(page, of: source, font: font, color: palette.secondary)
        }

        // Cut at the page's end, the sentence may end in the space before the next page's first word.
        let sentence = ReaderSentences.trimmingTrailingSpace(
            NSIntersectionRange(ReaderSentences.range(containing: word.location, in: source), page), in: source
        )
        guard sentence.length > 0 else {
            let isHeard = word.location >= NSMaxRange(page)
            return segment(page, of: source, font: font, color: isHeard ? palette.faint : palette.secondary)
        }

        func bracket(_ mark: String) -> AttributedString {
            var text = AttributedString(mark)
            text.font = Font(font as CTFont)
            text.foregroundColor = palette.text
            return text
        }

        let heard = NSRange(location: page.location, length: sentence.location - page.location)
        let coming = NSRange(location: NSMaxRange(sentence), length: NSMaxRange(page) - NSMaxRange(sentence))
        return segment(heard, of: source, font: font, color: palette.faint)
            + bracket("[")
            + segment(sentence, of: source, font: font, color: palette.text)
            + bracket("]")
            + segment(coming, of: source, font: font, color: palette.secondary)
    }

    private func segment(_ range: NSRange, of source: NSString, font: NSFont, color: Color) -> AttributedString {
        guard range.length > 0 else { return AttributedString() }
        var text = AttributedString(source.substring(with: range))
        text.font = Font(font as CTFont)
        text.foregroundColor = color
        for word in words(in: range) {
            let length = min(word.length, NSMaxRange(range) - word.location)
            guard let span = Range(NSRange(location: word.location - range.location, length: length), in: text) else { continue }
            text[span].link = URL(string: "listr-seek:\(word.start)")
        }
        return text
    }
}

enum ReaderSentences {
    /// The sentence (no trailing spaces) that holds `location`, found by the system's
    /// locale-aware sentence breaker. Only a window around `location` is scanned, so this is
    /// cheap enough for every 10 Hz tick.
    static func range(containing location: Int, in text: NSString) -> NSRange {
        let start = max(0, location - 2000)
        let window = NSRange(location: start, length: min(text.length, location + 2000) - start)
        var found = NSRange(location: location, length: 0)
        text.enumerateSubstrings(in: window, options: [.bySentences, .substringNotRequired]) { _, range, _, stop in
            if location >= range.location, location < NSMaxRange(range) {
                found = range
                stop.pointee = true
            }
        }
        // The sentence breaker keeps the spaces after the full stop; the closing bracket must not.
        return trimmingTrailingSpace(found, in: text)
    }

    static func trimmingTrailingSpace(_ range: NSRange, in text: NSString) -> NSRange {
        var range = range
        while range.length > 0, let scalar = UnicodeScalar(text.character(at: NSMaxRange(range) - 1)),
              CharacterSet.whitespacesAndNewlines.contains(scalar) {
            range.length -= 1
        }
        return range
    }
}
