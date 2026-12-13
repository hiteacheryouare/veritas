import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// TB-12's shell: the offer follows a split the user adds, never an edit, and
/// Assign sends its one command (docs/finance/to-budget.md TB-12.1, TB-12.6, TB-12.7).
@MainActor
struct WithholdingTests {
	let session = AccountsFakeSession()

	/// WH-1's offer: C-16, six envelopes, 165600 withheld.
	static func c16(requiresConfirm: Bool = false) -> WithholdingOffer {
		let rows: [(String, String, Int64)] = [("fed", "Federal", 50_000), ("state", "State", 20_000), ("fica", "FICA", 30_600), ("401k", "Retirement", 40_000), ("hsa", "HSA", 10_000), ("health", "Health", 15_000)]
		return WithholdingOffer(
			month: Month(year: 2026, month: 11),
			rows: rows.map { WithholdingRow(categoryId: $0.0, name: $0.1, hidden: false, amount: $0.2, shortBy: 0) },
			total: 165_600, envelopes: 6, toBudgetAfter: 234_400, requiresConfirm: requiresConfirm
		)
	}

	func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: AccountsFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(directory: URL(filePath: "/tmp/budget"))
		return workspace
	}

	/// A deposit of 2,344.00 split into 4,000.00 of pay and 1,656.00 out.
	func addedPaycheck(_ workspace: WorkspaceModel) async -> (TransactionEditorModel, String) {
		let editor = TransactionEditorModel(workspace: workspace, accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		editor.isDeposit = true
		editor.typeAmount("2344")
		editor.addSplitLine()
		editor.splits[0].amount.type("4000")
		editor.splits[1].amount.type("-1656")
		#expect(await editor.save())
		let added = session.commands.last { if case .addTransaction = $0 { true } else { false } }
		guard case .addTransaction(let draft) = added else { Issue.record("no add"); return (editor, "") }
		return (editor, draft.id ?? "")
	}

	@Test func addingASplitAsksTheCoreAndOpensTheSheetWhenTheEditorCloses() async {
		let workspace = await workspace()
		session.withholdingAnswer = Self.c16()
		let (editor, id) = await addedPaycheck(workspace)
		#expect(session.withholdingAsked == [id])
		#expect(workspace.withholding == nil, "the editor is still on screen")
		workspace.presentWithholdingOffer()
		#expect(workspace.withholding?.title == "Assign $1,656.00 of withholding to 6 envelopes?")
		#expect(workspace.withholding?.toBudgetAfter == "To Budget will be $2,344.00")
		#expect(workspace.withholding?.notice == nil)
	}

	@Test func aCoreWithNothingToOfferOpensNoSheet() async {
		let workspace = await workspace()
		session.withholdingAnswer = nil
		let (editor, _) = await addedPaycheck(workspace)
		workspace.presentWithholdingOffer()
		#expect(workspace.withholding == nil)
	}

	@Test func anEditNeverAsks() async {
		let workspace = await workspace()
		session.withholdingAnswer = Self.c16()
		let lines = [
			RegisterLine(id: "pay", amount: 400_000, payeeId: nil, payeeName: nil, categoryId: "salary", categoryName: "Salary", notes: nil, transferAccountId: nil, counterpartId: nil),
			RegisterLine(id: "tax", amount: -165_600, payeeId: nil, payeeName: nil, categoryId: "fed", categoryName: "Federal", notes: nil, transferAccountId: nil, counterpartId: nil)
		]
		let row = AccountsFakeSession.row("pay", amount: 234_400, payee: "Employer", lines: lines)
		let editor = TransactionEditorModel(workspace: workspace, accountID: "checking", editing: row, reader: FakeAmounts.reader)
		await editor.load()
		#expect(await editor.save())
		workspace.presentWithholdingOffer()
		#expect(session.withholdingAsked.isEmpty)
		#expect(workspace.withholding == nil)
	}

	@Test func aPlainTransactionNeverAsks() async {
		let workspace = await workspace()
		session.withholdingAnswer = Self.c16()
		let editor = TransactionEditorModel(workspace: workspace, accountID: "checking", reader: FakeAmounts.reader)
		await editor.load()
		editor.typeAmount("36.40")
		editor.categoryID = "household"
		#expect(await editor.save())
		workspace.presentWithholdingOffer()
		#expect(session.withholdingAsked.isEmpty)
		#expect(workspace.withholding == nil)
	}

	@Test func notNowWritesNothingAndIsNotRemembered() async {
		let workspace = await workspace()
		session.withholdingAnswer = Self.c16()
		let (editor, _) = await addedPaycheck(workspace)
		workspace.presentWithholdingOffer()
		let before = session.commands.count
		workspace.withholding?.decline()
		#expect(workspace.withholding == nil)
		#expect(workspace.withholdingResult == nil)
		#expect(session.commands.count == before, "TB-12.6: no write")
		workspace.presentWithholdingOffer()
		#expect(workspace.withholding == nil, "no second prompt for the same save")
	}

	@Test func assignSendsItsCommandOnceAndTheResultLineOffersUndo() async throws {
		let workspace = await workspace()
		session.withholdingAnswer = Self.c16()
		let (editor, id) = await addedPaycheck(workspace)
		workspace.presentWithholdingOffer()
		let sheet = try #require(workspace.withholding)
		await sheet.assign()
		await sheet.assign()
		#expect(session.commands.filter { $0 == .assignWithholding(transactionId: id) }.count == 1, "TB-12.10: once per offer")
		#expect(workspace.withholding == nil)
		#expect(workspace.withholdingResult == "Assigned $700.00 to 2 envelopes", "the figures are what the command wrote, not the offer's")
		await workspace.undoWithholding()
		#expect(workspace.withholdingResult == nil)
	}

	@Test func dismissingTheResultLineRedrawsTheBanner() async {
		let workspace = await workspace()
		session.withholdingAnswer = Self.c16()
		let (editor, _) = await addedPaycheck(workspace)
		workspace.presentWithholdingOffer()
		await workspace.withholding?.assign()
		#expect(workspace.withholdingResult != nil)
		let changed = Changed()
		withObservationTracking { _ = workspace.withholdingResult } onChange: { changed.set() }
		workspace.dismissWithholdingResult()
		#expect(changed.value)
		#expect(workspace.withholdingResult == nil)
	}

	@Test func anOfferWaitsForItsOwnStepAndIsOfferedOnce() async {
		let workspace = await workspace()
		session.withholdingAnswer = Self.c16()
		let (editor, _) = await addedPaycheck(workspace)
		await workspace.perform(.setBudget(month: Month(year: 2026, month: 11), categoryId: "fed", amount: 1))
		workspace.presentWithholdingOffer()
		#expect(workspace.withholding == nil, "another step came first, so this is not the paycheck's moment")
		workspace.presentWithholdingOffer()
		#expect(workspace.withholding == nil, "and it does not wait for a later sheet")
	}

	@Test func anOfferIsDroppedWhenAStepLandsWhileTheCoreIsAsked() async {
		let workspace = await workspace()
		session.withholdingAnswer = Self.c16()
		session.withholdingGate = { await workspace.perform(.setBudget(month: Month(year: 2026, month: 11), categoryId: "fed", amount: 1)) }
		let (editor, _) = await addedPaycheck(workspace)
		workspace.presentWithholdingOffer()
		#expect(workspace.withholding == nil)
	}

	@Test func theResultLineGoesWhenAnotherStepIsTaken() async throws {
		let workspace = await workspace()
		session.withholdingAnswer = Self.c16()
		let (editor, _) = await addedPaycheck(workspace)
		workspace.presentWithholdingOffer()
		await workspace.withholding?.assign()
		#expect(workspace.withholdingResult != nil)
		await workspace.perform(.setBudget(month: Month(year: 2026, month: 11), categoryId: "fed", amount: 1))
		#expect(workspace.withholdingResult == nil, "Undo would now undo something else")
	}

	@Test func theListNamesHiddenEnvelopesAndWhatIsShort() {
		// WH-5 and WH-7
		let format = MoneyFormat()
		let covered = WithholdingRow(categoryId: "a", name: "Federal", hidden: false, amount: 50_000, shortBy: 0)
		let short = WithholdingRow(categoryId: "b", name: "FICA", hidden: false, amount: 30_000, shortBy: 600)
		let hidden = WithholdingRow(categoryId: "c", name: "Health", hidden: true, amount: 0, shortBy: 15_000)
		#expect(WithholdingWords.name(covered) == "Federal")
		#expect(WithholdingWords.name(hidden) == "Health (hidden)")
		#expect(WithholdingWords.short(covered, format: format) == nil)
		#expect(WithholdingWords.short(short, format: format) == "short $6.00")
		#expect(WithholdingWords.line(hidden, format: format) == "Health (hidden), $0.00, short $150.00")
	}

	@Test func theNoticeAndTheCountFollowTheCore() {
		// WH-10
		let format = MoneyFormat()
		#expect(WithholdingWords.notice(Self.c16()) == nil)
		#expect(WithholdingWords.notice(Self.c16(requiresConfirm: true)) == ToBudgetWords.oldScalePlanNote)
		var one = Self.c16()
		one.envelopes = 1
		one.total = 50_000
		#expect(WithholdingWords.title(one, format: format) == "Assign $500.00 of withholding to 1 envelope?")
		#expect(WithholdingWords.result(assigned: 50_000, count: 1, format: format) == "Assigned $500.00 to 1 envelope")
	}
}

private final class Changed: @unchecked Sendable {
	private let lock = NSLock()
	private var fired = false
	var value: Bool { lock.withLock { fired } }
	func set() { lock.withLock { fired = true } }
}
