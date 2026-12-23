import AppKit
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// A register's text cells hold one line and end in an ellipsis when their
/// column is too narrow, as the date and figure cells do. A payee's arrow and
/// a note's tags are styled text, which carried no line break of their own and
/// wrapped onto clipped lines instead.
@MainActor
@Suite(.serialized)
struct RegisterCellTruncationTests {
	@Test(arguments: [
		(RegisterTable.Column.notes, CGFloat(160)),
		(.notes, 60),
		(.payee, 70)
	])
	func aLongValueStaysOnOneLineAndEndsInAnEllipsis(column: RegisterTable.Column, width: CGFloat) async throws {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		let model = RegisterModel(workspace: workspace, scope: .onBudget)
		await model.load()
		var row = try #require(model.loadedRows.first { $0.isTransfer }, "a transfer, whose payee reads ← From or → To")
		row.notes = "Debt paydown 331.80, interest 80.20 #carloan, and a reminder about the escrow"

		let cell = RegisterCell(column: column)
		cell.frame = CGRect(x: 0, y: 0, width: width, height: 28)
		let container = NSView(frame: cell.frame)
		container.addSubview(cell)
		cell.show(row, column: column, model: model, notes: RegisterNotesContext(), toggle: { _ in })
		container.layoutSubtreeIfNeeded()
		#expect(cell.frame.width == width)
		let label = try #require(cell.textField)
		let text = label.attributedStringValue
		try #require(text.length > 0)

		let oneLine = try #require(label.font).boundingRectForFont.height
		let drawn = try #require(label.cell).cellSize(forBounds: CGRect(x: 0, y: 0, width: label.frame.width, height: 1000))
		#expect(drawn.height <= oneLine + 4, "\(column) at \(width) draws \(drawn.height) high, more than one line of \(oneLine)")
		#expect(label.frame.width < text.size().width, "the value is wider than its column, so this checks truncation")
		text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { style, range, _ in
			#expect((style as? NSParagraphStyle)?.lineBreakMode == .byTruncatingTail, "\(column): \(text.attributedSubstring(from: range).string) ends in an ellipsis")
		}
	}
}
