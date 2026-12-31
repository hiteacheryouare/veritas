import Testing
@testable import VeritasKit

/// A dialog whose Save says what's missing.
@MainActor
protocol AsksForMissing {
	var canSave: Bool { get }
	var linesToRead: LinesToRead { get }
	/// What the dialog says by itself about a press that saved nothing.
	var said: String? { get }
	func press(having read: LinesToRead) async -> Bool
}

extension CardMoneyModel: AsksForMissing {
	var said: String? { problem }
	func press(having read: LinesToRead) async -> Bool { await save(having: read) }
}

extension CardFormModel: AsksForMissing {
	var said: String? { problem }
	func press(having read: LinesToRead) async -> Bool { await save(having: read) != nil }
}

extension MoveMoneyModel: AsksForMissing {
	var said: String? { problem }
	func press(having read: LinesToRead) async -> Bool { await save(having: read) }
}

extension BillPayModel: AsksForMissing {
	var said: String? { amount.problem ?? linesProblem }
	func press(having read: LinesToRead) async -> Bool { await save(having: read) }
}

extension BudgetSplitModel: AsksForMissing {
	var said: String? { problem }
	func press(having read: LinesToRead) async -> Bool { await save(having: read) }
}

/// Save is on though nothing can be saved, and one press says `line` and saves nothing.
@MainActor
func expectAsks(_ dialog: some AsksForMissing, _ line: String, _ location: SourceLocation = #_sourceLocation) async {
	#expect(!dialog.canSave && dialog.linesToRead.asksForMissing, "Save is on to say what's missing", sourceLocation: location)
	let read = dialog.linesToRead.pressed(dialog.linesToRead)
	#expect(await !dialog.press(having: read), sourceLocation: location)
	let stop = if case .stopped(let stop)? = read.press?.state { stop } else { dialog.linesToRead.stop(since: read) }
	let missing: String? = if case .missing(let missing)? = stop { missing.says } else { nil }
	#expect((dialog.said ?? missing) == line, sourceLocation: location)
}

/// Save is off, or on with nothing to ask for. It never asks for something while it could save.
@MainActor
func expectNothingMissing(_ dialog: some AsksForMissing, canSave: Bool, _ location: SourceLocation = #_sourceLocation) {
	#expect(dialog.canSave == canSave && !dialog.linesToRead.asksForMissing, "\(String(describing: dialog.linesToRead.missing))", sourceLocation: location)
}
