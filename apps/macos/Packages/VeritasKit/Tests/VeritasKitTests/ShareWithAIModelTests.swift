import Foundation
import Observation
import Testing
import VeritasCore
@testable import VeritasKit

final class SnapshotFakeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var readOnly: ReadOnlyKind?
	@Guarded var asked: [AiSnapshotOptions] = []
	@Guarded var export = AiSnapshotExport(json: "{}", markdown: "# Snapshot", transactionsListed: 0, transactionsInRange: 0)
	@Guarded var failure: (any Error)?
	/// While true, a read waits here until `release()`, and `markdown` is whatever it was when the read began.
	@Guarded var holding = false
	@Guarded var waiting: CheckedContinuation<Void, Never>?

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: readOnly, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}

	func aiSnapshot(_ options: AiSnapshotOptions, today: String, asOf: String) async throws -> AiSnapshotExport {
		asked.append(options)
		if let failure { throw failure }
		let answer = AiSnapshotExport(json: export.json, markdown: options.hidePayees ? "hidden" : export.markdown, transactionsListed: export.transactionsListed, transactionsInRange: export.transactionsInRange)
		if holding {
			await withCheckedContinuation { waiting = $0 }
		}
		return answer
	}

	func release() {
		holding = false
		waiting?.resume()
		waiting = nil
	}
}

final class SnapshotFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: SnapshotFakeSession
	init(session: SnapshotFakeSession) { self.session = session }
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

@MainActor
final class RecordingPasteboard: TextPasteboard {
	var copies: [String] = []
	var contents: String?
	func copy(_ text: String) { copies.append(text) }
	func text() -> String? { contents }
}

final class Redraw: @unchecked Sendable {
	@Guarded var asked = false
}

@MainActor
struct ShareWithAIModelTests {
	let session = SnapshotFakeSession()
	let pasteboard = RecordingPasteboard()

	func model() async -> ShareWithAIModel {
		let workspace = WorkspaceModel(library: SnapshotFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return ShareWithAIModel(workspace: workspace, pasteboard: pasteboard)
	}

	@Test func aPreviewDrawnBeforeTheFirstReadIsToldWhenItArrives() async {
		let model = await model()
		let redraw = Redraw()
		withObservationTracking { _ = model.preview } onChange: { redraw.asked = true }
		await model.refresh()
		#expect(redraw.asked, "the sheet would spin forever on Building snapshot")
		#expect(model.preview != nil)
	}

	@Test func theSheetStartsFromTheCoresDefaults() async {
		let model = await model()
		let defaults = aiSnapshotDefaults()
		#expect(model.hideNotes == defaults.hideNotes)
		#expect(model.hidePayees == defaults.hidePayees)
		#expect(model.amounts == defaults.amounts)
		#expect(model.includesTransactions)
		#expect(model.transactionMonths == defaults.transactionMonths)
		#expect(model.options == defaults)
	}

	@Test func theChoicesReachTheCoreAsOptions() async {
		let model = await model()
		model.hidePayees = true
		model.hideNotes = false
		model.amounts = .roundTo100
		model.transactionMonths = 12
		await model.refresh()
		var expected = aiSnapshotDefaults()
		expected.hidePayees = true
		expected.hideNotes = false
		expected.amounts = .roundTo100
		expected.transactionMonths = 12
		#expect(session.asked.last == expected)
	}

	@Test func turningTheTransactionListOffSendsNoRange() async {
		let model = await model()
		model.includesTransactions = false
		await model.refresh()
		#expect(session.asked.last?.transactionMonths == nil)
	}

	@Test func copyHandsOverTheCoresTextAsItIs() async {
		session.export = AiSnapshotExport(json: "{\"a\": 1}", markdown: "# Budget", transactionsListed: 0, transactionsInRange: 0)
		let model = await model()
		model.copy(.markdown)
		#expect(pasteboard.copies.isEmpty, "nothing to copy before the first read")
		await model.refresh()
		model.copy(.markdown)
		model.copy(.json)
		#expect(pasteboard.copies == ["# Budget", "{\"a\": 1}"])
		#expect(model.copied == .json)
	}

	@Test func fileNamesCarryTheBudgetNameAndTheFormat() async {
		let model = await model()
		#expect(model.fileName(.markdown).hasPrefix("Household snapshot "))
		#expect(model.fileName(.markdown).hasSuffix(".md"))
		#expect(model.fileName(.json).hasSuffix(".json"))
	}

	@Test func theMarkdownPreviewStopsAtItsLineLimit() async {
		let long = (1...(ShareWithAIModel.previewLines + 30)).map { "line \($0)" }.joined(separator: "\n")
		session.export = AiSnapshotExport(json: "{}", markdown: long, transactionsListed: 0, transactionsInRange: 0)
		let model = await model()
		await model.refresh()
		let preview = model.preview
		#expect(preview?.isCut == true)
		#expect(preview?.text.split(separator: "\n").count == ShareWithAIModel.previewLines)
		#expect(model.text(.markdown) == long, "copying still gets all of it")

		session.export = AiSnapshotExport(json: "{}", markdown: "short", transactionsListed: 0, transactionsInRange: 0)
		await model.refresh()
		#expect(model.preview?.isCut == false)
	}

	@Test func aCutTransactionListIsReportedFromTheCoresCounts() async {
		session.export = AiSnapshotExport(json: "{}", markdown: "x", transactionsListed: 2_000, transactionsInRange: 5_400)
		let model = await model()
		#expect(!model.transactionsAreCut)
		await model.refresh()
		#expect(model.transactionsAreCut)
		session.export = AiSnapshotExport(json: "{}", markdown: "x", transactionsListed: 40, transactionsInRange: 40)
		await model.refresh()
		#expect(!model.transactionsAreCut)
	}

	@Test func aRefusedReadShowsTheCoresMessageAndClearsTheOldPreview() async {
		let model = await model()
		await model.refresh()
		#expect(model.export != nil)
		session.failure = FfiError.Invalid(message: "Choose 1 to 24 months.")
		await model.refresh()
		#expect(model.export == nil)
		#expect(model.problem == "Choose 1 to 24 months.")
		model.copy(.markdown)
		#expect(pasteboard.copies.isEmpty)
	}

	@Test func aNewReadForgetsWhichFormatWasCopied() async {
		let model = await model()
		await model.refresh()
		model.copy(.json)
		#expect(model.copied == .json)
		model.hideNotes.toggle()
		await model.refresh()
		#expect(model.copied == nil)
	}

	@Test func copyAndSaveGiveNothingWhileAReadForNewChoicesIsStillRunning() async {
		session.export = AiSnapshotExport(json: "{\"payee\": \"Corner Cafe\"}", markdown: "- Corner Cafe", transactionsListed: 0, transactionsInRange: 0)
		let model = await model()
		await model.refresh()
		#expect(model.text(.markdown) == "- Corner Cafe")

		session.holding = true
		model.hidePayees = true
		let read = Task { await model.refresh() }
		while session.waiting == nil { await Task.yield() }

		#expect(model.isReading)
		#expect(model.current == nil, "the text on hand was built with payees shown")
		#expect(model.text(.markdown) == nil)
		#expect(model.text(.json) == nil)
		#expect(model.preview == nil)
		model.copy(.markdown)
		model.copy(.json)
		#expect(pasteboard.copies.isEmpty)
		#expect(model.copied == nil)

		session.release()
		await read.value
		#expect(!model.isReading)
		model.copy(.markdown)
		#expect(pasteboard.copies == ["hidden"])
	}

	@Test func aReadThatAnswersForOldChoicesNeverReplacesTheNewerOne() async {
		let model = await model()
		session.holding = true
		let first = Task { await model.refresh() }
		while session.waiting == nil { await Task.yield() }
		let held = session.waiting
		session.waiting = nil
		session.holding = false
		model.hidePayees = true
		await model.refresh()
		held?.resume()
		await first.value
		#expect(model.text(.markdown) == "hidden")
		#expect(!model.isReading)
	}

	@Test func aReadWithNoOpenBudgetLeavesNothingToCopy() async {
		let workspace = WorkspaceModel(library: SnapshotFakeLibrary(session: session), format: MoneyFormat())
		let model = ShareWithAIModel(workspace: workspace, pasteboard: pasteboard)
		await model.refresh()
		#expect(model.current == nil)
		#expect(!model.isReading, "the sheet can still be closed")
		model.copy(.markdown)
		#expect(pasteboard.copies.isEmpty)
	}

	@Test func aNewReadClearsTheOldErrorBeforeItAnswers() async {
		let model = await model()
		session.failure = FfiError.Invalid(message: "Choose 1 to 24 months.")
		await model.refresh()
		#expect(model.problem != nil)

		session.failure = nil
		session.holding = true
		model.hideNotes.toggle()
		let read = Task { await model.refresh() }
		while session.waiting == nil { await Task.yield() }
		#expect(model.problem == nil)
		session.release()
		await read.value
	}

	@Test func leavingOutAccountsAndCategoriesReachesTheCoreAsIds() async {
		let model = await model()
		model.choices.setLeftOut(account: "checking", true)
		model.choices.setLeftOut(category: "rent", true)
		model.choices.setLeftOut(category: "fun", true)
		model.choices.setLeftOut(category: "rent", false)
		await model.refresh()
		#expect(session.asked.last?.leftOutAccountIds == ["checking"])
		#expect(session.asked.last?.leftOutCategoryIds == ["fun"])
	}

	@Test func percentagesAreAnAmountsChoiceTheCoreSees() async {
		let model = await model()
		model.amounts = .percent
		await model.refresh()
		#expect(session.asked.last?.amounts == .percent)
		#expect(model.choices.amounts == .percent)
	}

	@Test func theInstructionsToggleReachesTheOptionsAndStartsOff() async {
		let model = await model()
		#expect(!model.appendInstructions)
		#expect(!model.options.appendInstructions)
		model.appendInstructions = true
		await model.refresh()
		#expect(session.asked.last?.appendInstructions == true)
	}

	@Test func textBuiltBeforeALeaveOutIsNeverHandedOut() async {
		let model = await model()
		await model.refresh()
		#expect(model.current != nil)
		model.leftOutAccountIds = ["checking"]
		#expect(model.current == nil, "the text on hand still has that account's rows")
		model.copy(.markdown)
		#expect(pasteboard.copies.isEmpty)
	}
}
