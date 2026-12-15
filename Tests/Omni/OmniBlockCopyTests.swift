// [block-copy] Jon (2026-12-15): a drafted text message in a reply's quote couldn't be copied. A tap on a quote copies
// its words as a person would paste them (no `>` marks, list numbers kept, links as their addresses, paragraphs a
// blank line apart), and Select Text opens with the whole message selected.

import Foundation
import Testing
import UIKit
@testable import HermesHQNative

@MainActor struct OmniBlockCopyTests {
    let style = ChatStyle.make(category: .large)

    private func quoteText(_ markdown: String) -> NSAttributedString {
        let r = MarkdownRenderer.render(markdown, style: style)
        for block in r.blocks { if case .quote(let q, _) = block { return q } }
        Issue.record("no quote in \(r.blocks)")
        return NSAttributedString()
    }

    @Test func aDraftedTextInAQuoteCopiesAsItWouldBeSent() {
        let q = quoteText("Here's a text you can send:\n\n> Hi Sam, running **10 min** late.\n> See you at the shop.\n>\n> Jon")
        let copied = BlockCopy.plain(q)
        #expect(!copied.contains(">"))
        #expect(!copied.contains("**"))
        #expect(!copied.contains("\u{2028}"))
        #expect(copied == "Hi Sam, running 10 min late.\nSee you at the shop.\n\nJon")
    }

    @Test func aListInAQuoteKeepsItsNumbersOneItemPerLine() {
        let q = quoteText("> Steps:\n>\n> 1. Open the app\n> 2. Tap Send")
        let copied = BlockCopy.plain(q)
        #expect(copied.contains("1. Open the app\n2. Tap Send"), "got: \(copied)")
        #expect(!copied.contains("\t"))
    }

    @Test func aLinkCopiesAsItsAddress() {
        let q = quoteText("> Book here: [our page](https://omniaiagency.co/book) today")
        #expect(BlockCopy.plain(q) == "Book here: https://omniaiagency.co/book today")
        // A link already drawn as its address stays as written.
        let bare = BlockCopy.plain(quoteText("> Go to https://omniaiagency.co now"))
        #expect(bare.hasPrefix("Go to ") && bare.contains("omniaiagency.co") && bare.hasSuffix(" now"), "got: \(bare)")
    }

    @Test func mailAndPhoneLinksKeepTheirWordsWhenTheyAreTheAddress() {
        #expect(BlockCopy.address(URL(string: "mailto:jon@omniaiagency.co")!, words: "jon@omniaiagency.co") == nil)
        #expect(BlockCopy.address(URL(string: "mailto:jon@omniaiagency.co")!, words: "email Jon") == "jon@omniaiagency.co")
        #expect(BlockCopy.address(URL(string: "https://example.com/a")!, words: "example.com/a") == nil)
        #expect(BlockCopy.address(URL(string: "https://example.com/a")!, words: "the page") == "https://example.com/a")
    }

    @Test func theDrawingsOwnMarksNeverReachTheClipboard() {
        #expect(BlockCopy.clean("\u{201C}Hello there\u{201D}", drawnMarks: true) == "Hello there")
        #expect(BlockCopy.clean("\u{201C}Hello there\u{201D}") == "\u{201C}Hello there\u{201D}", "real quote marks stay")
        #expect(BlockCopy.clean("a\u{2060}b\u{00A0}c\u{FFFC}  \n") == "ab c")
        #expect(BlockCopy.clean("line one  \u{2028}line two") == "line one\nline two")
    }

    @Test func paragraphsGetABlankLineListItemsDoNot() {
        #expect(BlockCopy.paragraphs("one\ntwo") == "one\n\ntwo")
        #expect(BlockCopy.paragraphs("1.\tone\n2.\ttwo") == "1.\tone\n2.\ttwo")
        #expect(BlockCopy.paragraphs("•\tone\n•\ttwo\nAfter") == "•\tone\n•\ttwo\n\nAfter")
        #expect(BlockCopy.paragraphs("solo") == "solo")
    }

    @Test func selectTextOpensWithTheWholeMessageSelected() {
        #expect(SelectTextStart.range("Hello there") == NSRange(location: 0, length: 11))
        #expect(SelectTextStart.range("\n  Hi\n") == NSRange(location: 3, length: 2))
        #expect(SelectTextStart.range("  \n").length == 0)
    }

    @Test func aQuoteKeepsRoomForItsCopyGlyph() {
        #expect(BlockCopy.quoteRoom > 0)
    }
}
