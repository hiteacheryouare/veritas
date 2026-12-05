import Foundation

/// A note's Markdown as blocks a view can lay out. Actual renders notes with
/// remark (GFM, single newlines kept as line breaks); this follows it for the
/// blocks a note realistically uses: paragraphs, headings, lists, quotes,
/// code and rules. Inline bold, italic, strikethrough, code and links stay in
/// each block's `text`.
public struct NoteBlock: Identifiable, Equatable, Sendable {
	public enum Kind: Equatable, Sendable {
		case paragraph
		case heading(level: Int)
		case bullet(depth: Int)
		case numbered(ordinal: Int, depth: Int)
		case quote
		case code
		case rule
	}

	public let id: Int
	public let kind: Kind
	public let text: AttributedString
}

public enum NoteMarkdown {
	public static func blocks(_ note: String) -> [NoteBlock] {
		let source = keepingLineBreaks(note)
		let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
		guard let parsed = try? AttributedString(markdown: source, options: options) else {
			return [NoteBlock(id: 0, kind: .paragraph, text: AttributedString(note))]
		}
		var blocks: [NoteBlock] = []
		var current: (intent: PresentationIntent?, text: AttributedString)?
		func flush() {
			guard let current else { return }
			blocks.append(NoteBlock(id: blocks.count, kind: kind(of: current.intent), text: trimmed(current.text)))
		}
		for run in parsed.runs {
			let piece = AttributedString(parsed[run.range])
			if let open = current, open.intent == run.presentationIntent {
				current?.text.append(piece)
			} else {
				flush()
				current = (run.presentationIntent, piece)
			}
		}
		flush()
		return blocks.filter { $0.kind == .rule || !$0.text.characters.isEmpty }
	}

	/// remark-breaks: a single newline inside a paragraph is a line break, which
	/// Markdown only gives to a line ending in two spaces.
	static func keepingLineBreaks(_ note: String) -> String {
		var fenced = false
		let lines = note.components(separatedBy: "\n")
		return lines.enumerated().map { index, line in
			if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle() }
			let next = index + 1 < lines.count ? lines[index + 1] : nil
			let continues = next.map { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? false
			let isBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
			return fenced || isBlank || !continues || line.hasSuffix("  ") ? line : line + "  "
		}.joined(separator: "\n")
	}

	private static func trimmed(_ text: AttributedString) -> AttributedString {
		var text = text
		while text.characters.last?.isNewline == true {
			text.characters.removeLast()
		}
		return text
	}

	private static func kind(of intent: PresentationIntent?) -> NoteBlock.Kind {
		guard let intent else { return .paragraph }
		var listDepth = 0
		var ordinal: Int?
		var ordered = false
		var kind = NoteBlock.Kind.paragraph
		var isQuote = false
		for component in intent.components.reversed() {
			switch component.kind {
			case .header(let level): kind = .heading(level: level)
			case .codeBlock: kind = .code
			case .thematicBreak: kind = .rule
			case .blockQuote: isQuote = true
			case .orderedList: listDepth += 1; ordered = true
			case .unorderedList: listDepth += 1; ordered = false
			case .listItem(let value): ordinal = value
			default: break
			}
		}
		if kind == .paragraph, listDepth > 0, let ordinal {
			return ordered ? .numbered(ordinal: ordinal, depth: listDepth) : .bullet(depth: listDepth)
		}
		return kind == .paragraph && isQuote ? .quote : kind
	}
}
