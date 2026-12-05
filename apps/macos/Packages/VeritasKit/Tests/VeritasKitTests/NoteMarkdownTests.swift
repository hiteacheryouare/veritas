import Foundation
import Testing
@testable import VeritasKit

struct NoteMarkdownTests {
	private func plain(_ block: NoteBlock) -> String { String(block.text.characters) }

	@Test func paragraphsSplitOnBlankLinesAndKeepSingleNewlines() {
		let blocks = NoteMarkdown.blocks("first line\nsecond line\n\nnext paragraph")
		#expect(blocks.map(\.kind) == [.paragraph, .paragraph])
		#expect(plain(blocks[0]).contains("first line"))
		#expect(plain(blocks[0]).contains("\n") || plain(blocks[0]).contains("\u{2028}"))
		#expect(plain(blocks[1]) == "next paragraph")
	}

	@Test func headingsListsQuotesCodeAndRulesBecomeBlocks() {
		let note = """
		# Plan

		- one
		- two
		  - nested

		1. first
		2. second

		> quoted

		```
		let x = 1
		```

		---
		"""
		let kinds = NoteMarkdown.blocks(note).map(\.kind)
		#expect(kinds.first == .heading(level: 1))
		#expect(kinds.contains(.bullet(depth: 1)))
		#expect(kinds.contains(.bullet(depth: 2)))
		#expect(kinds.contains(.numbered(ordinal: 2, depth: 1)))
		#expect(kinds.contains(.quote))
		#expect(kinds.contains(.code))
		#expect(kinds.last == .rule)
	}

	@Test func inlineEmphasisStaysInTheBlockText() {
		let block = NoteMarkdown.blocks("pay **before** the 5th").first
		#expect(block.map(plain) == "pay before the 5th")
		let strong = block?.text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
		#expect(strong == true)
	}

	@Test func anEmptyNoteHasNoBlocks() {
		#expect(NoteMarkdown.blocks("").isEmpty)
		#expect(NoteMarkdown.blocks("  \n ").isEmpty)
	}
}
