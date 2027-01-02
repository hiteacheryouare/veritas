import AppKit
import CoreText
import VeritasDesign
import VeritasKit

/// A statement as US Letter pages: a branded cover, the paper's header on
/// every page, rows that never leave a heading alone at the foot of a page,
/// page numbers, and a back page that carries the footnote once (ST-3).
@MainActor
enum StatementPDF {
	static let pageNumberSpace: CGFloat = 28

	static func data(_ document: StatementDocument, format: MoneyFormat) -> Data {
		data([document], title: "\(document.entity) \(document.title)", format: format)
	}

	/// What a file's cover and back page say: one statement's own title and
	/// period, or for a set, each statement's period on its own line.
	static func cover(_ documents: [StatementDocument], entity: String? = nil) -> ReportCover {
		let isSet = documents.count != 1
		return ReportCover(
			report: isSet ? "Financial statements" : documents.first?.title ?? "",
			period: documents.map { isSet ? "\($0.title): \($0.basis)" : $0.basis }.joined(separator: "\n"),
			budget: documents.first?.entity ?? entity ?? "",
			footnote: "\(StatementDocument.footnoteMark) \(StatementDocument.footnote)"
		)
	}

	/// A packet's pages in one file, each statement starting on a new page with its
	/// notes under it, numbered through the pages between the cover and the back
	/// page. Without a `packet`, the statements as given.
	static func data(
		_ documents: [StatementDocument], title: String, format: MoneyFormat,
		packet: StatementPacket? = nil, charts: [String: PacketChartContent] = [:], entity: String? = nil
	) -> Data {
		pages(documents, title: title, format: format, packet: packet, charts: charts, entity: entity).data() ?? Data()
	}

	static func pages(
		_ documents: [StatementDocument], title: String, format: MoneyFormat,
		packet: StatementPacket? = nil, charts: [String: PacketChartContent] = [:], entity: String? = nil
	) -> PagedPDF {
		let packet = packet ?? StatementPacket(pages: documents.map { PacketPage(content: .statement($0.kind)) })
		let included = packet.pages.compactMap { page -> StatementDocument? in
			guard case .statement(let kind) = page.content else { return nil }
			return documents.first { $0.kind == kind }
		}
		let sheets = packet.pages.flatMap { sheets(for: $0, documents: documents, packet: packet, charts: charts, format: format) }
		let cover = cover(included, entity: entity)
		let size = CGSize(width: PaperMetrics.width, height: PaperMetrics.height)
		let drawn: [PagedPDF.Page] = sheets.enumerated().map { index, sheet in
			let number = sheets.count > 1 ? "Page \(index + 1) of \(sheets.count)" : nil
			return { draw(sheet, number: number, format: format, in: $0, size: size) }
		}
		return PagedPDF(
			size: size,
			info: [kCGPDFContextTitle: title, kCGPDFContextCreator: "Veritas"],
			pages: [{ ReportCoverPages.drawCover(cover, in: $0, size: size) }] + drawn + [{ ReportCoverPages.drawBackPage(cover, in: $0, size: size) }]
		)
	}

	private static func draw(_ sheet: Sheet, number: String?, format: MoneyFormat, in context: CGContext, size: CGSize) {
		if case .chart(let content) = sheet {
			return PacketChartPage.draw(content, format: format, number: number, in: context, size: size)
		}
		context.beginPDFPage(nil)
		context.translateBy(x: 0, y: PaperMetrics.height)
		context.scaleBy(x: 1, y: -1)
		NSGraphicsContext.saveGraphicsState()
		NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
		switch sheet {
		case .statement(let document, let lines, let isLast, let notes):
			drawStatementPage(document, lines: lines, isLast: isLast, notes: notes, format: format, context: context)
		case .text(let text, let range, let top, let height):
			PacketText.draw(text, range: range, at: CGPoint(x: PaperMetrics.side, y: top), width: contentWidth, height: height, in: context)
		case .chart:
			break
		}
		if let number {
			drawCentered(number, font: font(PaperMetrics.pageNumberSize), color: secondary, y: PaperMetrics.height - PaperMetrics.bottom + 12)
		}
		NSGraphicsContext.restoreGraphicsState()
		context.endPDFPage()
	}

	struct NoteSlice {
		let text: NSAttributedString
		let range: Range<Int>
		let top: CGFloat
		let height: CGFloat
	}

	enum Sheet {
		case statement(StatementDocument, lines: [StatementLine], isLast: Bool, notes: NoteSlice?)
		case text(NSAttributedString, range: Range<Int>, top: CGFloat, height: CGFloat)
		case chart(PacketChartContent)
	}

	static var pageTop: CGFloat { PaperMetrics.top }
	static var pageLimit: CGFloat { PaperMetrics.height - PaperMetrics.bottom - footer }

	/// Every physical page a packet page takes: a statement's own, its notes in what room is left under
	/// its last line and on pages after it, and Markdown pages that run on as long as the text does.
	static func sheets(for page: PacketPage, documents: [StatementDocument], packet: StatementPacket, charts: [String: PacketChartContent], format: MoneyFormat) -> [Sheet] {
		switch page.content {
		case .statement(let kind):
			guard let document = documents.first(where: { $0.kind == kind }) else { return [] }
			return statementSheets(document, note: packet.note(kind), format: format)
		case .preface(let text):
			return textSheets(PacketText.attributed(text), top: pageTop)
		case .custom(let title, let text):
			return textSheets(PacketText.attributed(text, headingFirst: title.isEmpty ? "Untitled page" : title), top: pageTop)
		case .chart:
			return charts[page.id].map { [.chart($0)] } ?? []
		}
	}

	static func textSheets(_ text: NSAttributedString, from first: Int = 0, top: CGFloat) -> [Sheet] {
		var sheets: [Sheet] = []
		var start = first
		while start < text.length {
			let fitted = PacketText.fit(text, from: start, in: CGSize(width: contentWidth, height: pageLimit - top))
			guard fitted.end > start else { break }
			sheets.append(.text(text, range: start..<fitted.end, top: top, height: pageLimit - top))
			start = fitted.end
		}
		return sheets
	}

	static func statementSheets(_ document: StatementDocument, note: String, format: MoneyFormat) -> [Sheet] {
		let pages = paginate(document, format: format)
		let notice = document.notice(format: format)
		var sheets: [Sheet] = pages.enumerated().map { index, lines in
			.statement(document, lines: lines, isLast: index == pages.count - 1, notes: nil)
		}
		let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, let last = pages.last else { return sheets }
		let text = notesText(trimmed)
		var y = pageTop + headerHeight
		var previous: StatementLine.Style?
		for line in last {
			y += height(line, after: previous)
			previous = line.style
		}
		if let notice { y += noticeHeight(notice) }
		let top = y + PaperMetrics.noticeGap
		var start = 0
		let room = pageLimit - top
		if room >= PacketText.bodySize * 4 {
			let fitted = PacketText.fit(text, from: 0, in: CGSize(width: contentWidth, height: room))
			if fitted.end > "Notes\n".utf16.count {
				sheets[sheets.count - 1] = .statement(document, lines: last, isLast: true, notes: NoteSlice(text: text, range: 0..<fitted.end, top: top, height: room))
				start = fitted.end
			}
		}
		return sheets + textSheets(text, from: start, top: pageTop)
	}

	static func notesText(_ markdown: String) -> NSAttributedString {
		PacketText.attributed(markdown, headingFirst: "Notes", titleFont: PacketText.prose(PaperMetrics.sectionSize, .bold))
	}

	private static func drawStatementPage(_ document: StatementDocument, lines: [StatementLine], isLast: Bool, notes: NoteSlice?, format: MoneyFormat, context: CGContext) {
		let hasGroups = document.lines.contains { $0.style == .group }
		var y = drawHeader(document)
		var previous: StatementLine.Style?
		for line in lines {
			y = draw(line, at: y, after: previous, format: format, hasGroups: hasGroups)
			previous = line.style
		}
		if isLast, let notice = document.notice(format: format) {
			drawNotice(notice, at: y)
		}
		if let notes {
			PacketText.draw(notes.text, range: notes.range, at: CGPoint(x: PaperMetrics.side, y: notes.top), width: contentWidth, height: notes.height, in: context)
		}
	}

	/// The lines on each page. A section or group heading moves to the next
	/// page with the row under it, and ST-4's notice stays with the last line.
	static func paginate(_ document: StatementDocument, format: MoneyFormat) -> [[StatementLine]] {
		let top = PaperMetrics.top + headerHeight
		let limit = PaperMetrics.height - PaperMetrics.bottom - footer
		var pages: [[StatementLine]] = [[]]
		var y = top
		for (index, line) in document.lines.enumerated() {
			let previous = pages.last?.last?.style
			var needed = height(line, after: previous)
			if line.style == .section || line.style == .group, index + 1 < document.lines.count {
				needed += height(document.lines[index + 1], after: line.style)
			}
			if y + needed > limit, !(pages.last?.isEmpty ?? true) {
				pages.append([])
				y = top
			}
			y += height(line, after: pages.last?.last?.style)
			pages[pages.count - 1].append(line)
		}
		if let notice = document.notice(format: format), y + noticeHeight(notice) > limit, pages[pages.count - 1].count > 1 {
			var page = pages.removeLast()
			var carried = [page.removeLast()]
			while page.count > 1, let heading = page.last, heading.style == .section || heading.style == .group {
				carried.insert(page.removeLast(), at: 0)
			}
			pages += [page, carried]
		}
		return pages
	}

	private static var ink: NSColor {
		let paper = ColorToken.textPaper.light
		return NSColor(srgbRed: paper.red, green: paper.green, blue: paper.blue, alpha: paper.alpha)
	}
	private static var secondary: NSColor { ink.withAlphaComponent(PaperMetrics.secondaryOpacity) }
	private static var problem: NSColor {
		let tone = ColorToken.moneyOverspent.light
		return NSColor(srgbRed: tone.red, green: tone.green, blue: tone.blue, alpha: tone.alpha)
	}
	private static var contentWidth: CGFloat { PaperMetrics.width - PaperMetrics.side * 2 }

	/// The space below the last row for the page number, above the bottom margin.
	static var footer: CGFloat { pageNumberSpace }

	private static var headerHeight: CGFloat {
		lineHeight(font(PaperMetrics.entitySize, .semibold)) + 6
			+ lineHeight(font(PaperMetrics.titleSize, .semibold)) + 2
			+ lineHeight(font(PaperMetrics.basisSize)) + PaperMetrics.headerGap
	}

	static func height(_ line: StatementLine, after previous: StatementLine.Style?) -> CGFloat {
		PaperMetrics.spaceAbove(line.style, after: previous) + lineHeight(rowFont(line.style)) + PaperMetrics.rowPadding * 2 + captionHeight(line)
	}

	private static func captionHeight(_ line: StatementLine) -> CGFloat {
		line.caption == nil ? 0 : lineHeight(font(PaperMetrics.captionSize))
	}

	private static func drawHeader(_ document: StatementDocument) -> CGFloat {
		var y = PaperMetrics.top
		drawCentered(document.entity, font: font(PaperMetrics.entitySize, .semibold), color: ink, y: y)
		y += lineHeight(font(PaperMetrics.entitySize, .semibold)) + 6
		drawCentered(document.title + StatementDocument.footnoteMark, font: font(PaperMetrics.titleSize, .semibold), color: ink, y: y)
		y += lineHeight(font(PaperMetrics.titleSize, .semibold)) + 2
		drawCentered(document.basis, font: font(PaperMetrics.basisSize), color: secondary, y: y)
		return y + lineHeight(font(PaperMetrics.basisSize)) + PaperMetrics.headerGap
	}

	private static func draw(_ line: StatementLine, at top: CGFloat, after previous: StatementLine.Style?, format: MoneyFormat, hasGroups: Bool) -> CGFloat {
		let rowFont = rowFont(line.style)
		let left = PaperMetrics.side
		let right = PaperMetrics.width - PaperMetrics.side
		let rowTop = top + PaperMetrics.spaceAbove(line.style, after: previous)
		let textTop = rowTop + PaperMetrics.rowPadding
		let titleFont = line.style == .group ? font(PaperMetrics.rowSize, italic: true) : rowFont
		let amountLeft = right - PaperMetrics.amountWidth
		let titleWidth = amountLeft - left - PaperMetrics.indent(line.style, hasGroups: hasGroups) - 12
		NSAttributedString(string: line.title, attributes: [.font: titleFont, .foregroundColor: ink])
			.draw(with: CGRect(x: left + PaperMetrics.indent(line.style, hasGroups: hasGroups), y: textTop, width: titleWidth, height: lineHeight(titleFont)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
		if let amount = line.amount {
			let text = NSAttributedString(string: format.statement(amount), attributes: [.font: rowFont, .foregroundColor: ink])
			text.draw(at: CGPoint(x: right - text.size().width, y: textTop))
		}
		if let caption = line.caption {
			let captionFont = font(PaperMetrics.captionSize)
			NSAttributedString(string: caption, attributes: [.font: captionFont, .foregroundColor: secondary])
				.draw(with: CGRect(x: left + PaperMetrics.indent(line.style, hasGroups: hasGroups), y: textTop + lineHeight(titleFont), width: titleWidth, height: lineHeight(captionFont)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
		}
		switch line.style {
		case .subtotal:
			rule(from: amountLeft, to: right, y: rowTop + 0.5, width: 1, color: ink.withAlphaComponent(PaperMetrics.ruleOpacity))
		case .total:
			rule(from: amountLeft, to: right, y: rowTop + 0.5, width: 1, color: ink)
		case .grand:
			let bottom = textTop + lineHeight(rowFont) + PaperMetrics.rowPadding
			rule(from: amountLeft, to: right, y: bottom, width: 0.75, color: ink)
			rule(from: amountLeft, to: right, y: bottom + 2.25, width: 0.75, color: ink)
		default:
			break
		}
		return rowTop + lineHeight(rowFont) + PaperMetrics.rowPadding * 2 + captionHeight(line)
	}

	private static func noticeText(_ notice: String) -> NSAttributedString {
		NSAttributedString(string: notice, attributes: [.font: font(PaperMetrics.rowSize), .foregroundColor: problem])
	}

	private static func noticeHeight(_ notice: String) -> CGFloat {
		PaperMetrics.noticeGap + ceil(noticeText(notice).boundingRect(with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin).height)
	}

	private static func drawNotice(_ notice: String, at top: CGFloat) {
		noticeText(notice).draw(with: CGRect(x: PaperMetrics.side, y: top + PaperMetrics.noticeGap, width: contentWidth, height: noticeHeight(notice)), options: .usesLineFragmentOrigin)
	}

	private static func rule(from x1: CGFloat, to x2: CGFloat, y: CGFloat, width: CGFloat, color: NSColor) {
		let path = NSBezierPath()
		path.move(to: CGPoint(x: x1, y: y))
		path.line(to: CGPoint(x: x2, y: y))
		path.lineWidth = width
		color.setStroke()
		path.stroke()
	}

	private static func drawCentered(_ text: String, font: NSFont, color: NSColor, y: CGFloat) {
		drawCentered(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]), y: y)
	}

	private static func drawCentered(_ text: NSAttributedString, y: CGFloat) {
		let width = min(text.size().width, contentWidth)
		text.draw(with: CGRect(x: (PaperMetrics.width - width) / 2, y: y, width: width, height: text.size().height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
	}

	private static func rowFont(_ style: StatementLine.Style) -> NSFont {
		font(PaperMetrics.size(style), PaperMetrics.isBold(style) ? .bold : .regular)
	}

	private static func lineHeight(_ font: NSFont) -> CGFloat {
		ceil(font.ascender - font.descender + font.leading)
	}

	/// New York, with tabular figures so amounts line up.
	static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular, italic: Bool = false) -> NSFont {
		var descriptor = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor
		descriptor = descriptor.withDesign(.serif) ?? descriptor
		if italic { descriptor = descriptor.withSymbolicTraits(.italic) }
		descriptor = descriptor.addingAttributes([.featureSettings: [[
			NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
			NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector
		]]])
		return NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size, weight: weight)
	}
}
