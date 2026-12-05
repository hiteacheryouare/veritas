import AppKit
import CoreText
import Foundation
import VeritasDesign

/// A packet page's Markdown as paper text: headings, paragraphs, lists and
/// quotes, with emphasis, code and links, set in the statements' serif.
enum PacketText {
	static let bodySize: CGFloat = 12
	static let lineSpacing: CGFloat = 3
	static let blockSpacing: CGFloat = 8

	static func prose(_ size: CGFloat, _ weight: NSFont.Weight = .regular, italic: Bool = false) -> NSFont {
		var descriptor = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor
		descriptor = descriptor.withDesign(.serif) ?? descriptor
		if italic { descriptor = descriptor.withSymbolicTraits(.italic) }
		return NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size, weight: weight)
	}

	static var ink: NSColor {
		let paper = ColorToken.textPaper.light
		return NSColor(srgbRed: paper.red, green: paper.green, blue: paper.blue, alpha: paper.alpha)
	}

	static func attributed(_ markdown: String, headingFirst title: String? = nil, titleFont: NSFont? = nil) -> NSAttributedString {
		let result = NSMutableAttributedString()
		if let title, !title.isEmpty {
			result.append(NSAttributedString(string: title + "\n", attributes: [
				.font: titleFont ?? prose(20, .semibold), .foregroundColor: ink,
				.paragraphStyle: paragraph(after: blockSpacing * 2)
			]))
		}
		guard let parsed = try? AttributedString(markdown: markdown, options: .init(allowsExtendedAttributes: true, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)) else {
			result.append(NSAttributedString(string: markdown, attributes: [.font: prose(bodySize), .foregroundColor: ink, .paragraphStyle: paragraph(after: blockSpacing)]))
			return result
		}
		var block: Int?
		var text = NSMutableAttributedString()
		func finish() {
			guard text.length > 0 else { return }
			result.append(text)
			result.append(NSAttributedString(string: "\n"))
			text = NSMutableAttributedString()
		}
		for run in parsed.runs {
			let components = run.presentationIntent?.components ?? []
			let identity = components.first?.identity
			if identity != block {
				finish()
				block = identity
				text.append(NSAttributedString(string: prefix(for: components), attributes: attributes(for: run, components: components)))
			}
			let piece = String(parsed[run.range].characters)
			text.append(NSAttributedString(string: piece, attributes: attributes(for: run, components: components)))
		}
		finish()
		if result.length > 0, result.string.hasSuffix("\n") { result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1)) }
		return result
	}

	private static func prefix(for components: [PresentationIntent.IntentType]) -> String {
		guard let item = components.first(where: { if case .listItem = $0.kind { true } else { false } }), case .listItem(let ordinal) = item.kind else { return "" }
		let ordered = components.contains { if case .orderedList = $0.kind { true } else { false } }
		return ordered ? "\(ordinal).\t" : "•\t"
	}

	private static func paragraph(after spacing: CGFloat, indent: CGFloat = 0, hanging: Bool = false) -> NSParagraphStyle {
		let style = NSMutableParagraphStyle()
		style.lineSpacing = lineSpacing
		style.paragraphSpacing = spacing
		style.firstLineHeadIndent = hanging ? indent - 16 : indent
		style.headIndent = indent
		if hanging { style.tabStops = [NSTextTab(textAlignment: .left, location: indent)] }
		return style
	}

	private static func attributes(for run: AttributedString.Runs.Run, components: [PresentationIntent.IntentType]) -> [NSAttributedString.Key: Any] {
		var size = bodySize
		var weight = NSFont.Weight.regular
		var italic = false
		var indent: CGFloat = 0
		var listed = false
		for component in components {
			switch component.kind {
			case .header(let level):
				size = [20, 16, 13.5, 12, 12, 12][min(max(level, 1), 6) - 1]
				weight = .semibold
			case .blockQuote:
				italic = true
				indent += 18
			case .listItem:
				listed = true
				indent += 24
			default:
				break
			}
		}
		let inline = run.inlinePresentationIntent ?? []
		if inline.contains(.stronglyEmphasized) { weight = .bold }
		if inline.contains(.emphasized) { italic = true }
		var attributes: [NSAttributedString.Key: Any] = [
			.font: inline.contains(.code) ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: weight) : prose(size, weight, italic: italic),
			.foregroundColor: ink,
			.paragraphStyle: paragraph(after: listed ? 3 : blockSpacing, indent: indent, hanging: listed)
		]
		if let link = run.link {
			attributes[.link] = link
			attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
		}
		return attributes
	}

	/// Draws `range` of `text` with its top-left at `origin`, in a context flipped to y down.
	static func draw(_ text: NSAttributedString, range: Range<Int>, at origin: CGPoint, width: CGFloat, height: CGFloat, in context: CGContext) {
		guard !range.isEmpty else { return }
		let setter = CTFramesetterCreateWithAttributedString(text)
		let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: height), transform: nil)
		let frame = CTFramesetterCreateFrame(setter, CFRange(location: range.lowerBound, length: range.count), path, nil)
		context.saveGState()
		context.translateBy(x: origin.x, y: origin.y + height)
		context.scaleBy(x: 1, y: -1)
		context.textMatrix = .identity
		CTFrameDraw(frame, context)
		context.restoreGState()
	}

	/// The part of `text` from `start` that fits in `size`, and the height it takes.
	static func fit(_ text: NSAttributedString, from start: Int, in size: CGSize) -> (end: Int, height: CGFloat, isDone: Bool) {
		guard start < text.length, size.height > 0 else { return (start, 0, start >= text.length) }
		let setter = CTFramesetterCreateWithAttributedString(text)
		var fitted = CFRange()
		let measured = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: start, length: 0), nil, size, &fitted)
		let end = fitted.location + fitted.length
		return (end, ceil(measured.height), end >= text.length)
	}
}
