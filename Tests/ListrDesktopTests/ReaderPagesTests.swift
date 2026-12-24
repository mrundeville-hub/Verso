import AppKit
import Testing
@testable import ListrDesktop

@Suite("Reader pages")
struct ReaderPagesTests {
    @Test("pages run in order, never overlap and hold every word of the chapter")
    func coversText() {
        let text = (1...300).map { "Paragraph \($0) has a few words in it to wrap." }.joined(separator: "\n\n")
        let pages = ReaderPages.split(text, font: .listrReading(size: 20), lineSpacing: 10, size: CGSize(width: 400, height: 300))

        #expect(pages.count > 5)
        for (a, b) in zip(pages, pages.dropFirst()) { #expect(NSMaxRange(a) <= b.location) }
        #expect(NSMaxRange(pages.last!) == (text as NSString).length)
        let joined = pages.map { (text as NSString).substring(with: $0) }.joined()
        #expect(joined.filter { !$0.isWhitespace } == text.filter { !$0.isWhitespace })
    }

    @Test("a page bigger than one stretch of layout is still filled to the end")
    func fillsBigPages() {
        let text = String(repeating: "Слова идут одно за другим. ", count: 2000)
        let size = CGSize(width: 1200, height: 1500)
        let pages = ReaderPages.split(text, font: .listrReading(size: 12), lineSpacing: 2, size: size)

        #expect(pages[0].length > 8000)
        #expect(NSMaxRange(pages.last!) == (text as NSString).length)
    }
}

@Suite("Reader sentences")
struct ReaderSentencesTests {
    @Test("finds the whole sentence around a word, Russian punctuation included")
    func findsSentence() {
        let text = "Все счастливые семьи похожи друг на друга. Всё смешалось в доме Облонских! Жена узнала…" as NSString
        let word = text.range(of: "доме").location
        let sentence = text.substring(with: ReaderSentences.range(containing: word, in: text))
        #expect(sentence == "Всё смешалось в доме Облонских!")
    }

    @Test("a page left over from a longer chapter does not read past a shorter one")
    @MainActor func stalePage() {
        let store = PlaybackStore()
        store.currentText = "A short new chapter."
        let page = store.highlightedPage(NSRange(location: 400, length: 900), font: .listrReading(size: 20))
        #expect(String(page.characters) == "A short new chapter.")
    }
}

@Suite("Voice names")
struct VoiceNameTests {
    @Test("Piper file names read as the speaker's name")
    func speakerName() {
        #expect(ConversionStore.speakerName("ru_RU-irina-medium") == "Irina")
        #expect(ConversionStore.speakerName("custom") == "custom")
    }
}
