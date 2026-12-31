import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Unpaid interest someone typed from their statement waits as an entry of its own, beside the months.
@MainActor
struct UnpaidInterestEntryTests {
	private let words = InterestWords(format: MoneyFormat(), style: .commaDot, today: "2026-04-10")
	private let typed = InterestEntry(
		accountId: "carloan", start: "2026-03-20", end: "2026-03-20", isLoan: true, amount: 9_000, rates: [], noRate: nil, candidate: nil, reconciledPast: nil, unpaidId: "u1"
	)
	private let march = InterestEntry(
		accountId: "carloan", start: "2026-03-01", end: "2026-03-20", isLoan: true, amount: 6_707,
		rates: [InterestRateDays(rateE8: 6_800_000, basis: .interestRate, start: "2026-03-01", end: "2026-03-20")], noRate: nil, candidate: nil, reconciledPast: nil
	)

	@Test func itIsNamedByItsDateAndNeverAsAMonth() {
		#expect(words.title(typed) == "Unpaid interest on Mar 20" && words.name(typed) == "Unpaid interest on Mar 20")
		#expect(words.first(typed, of: 3) == "Unpaid interest on Mar 20, the first of 3" && words.first(typed, of: 1) == "Unpaid interest on Mar 20")
		#expect(words.firstInterest(typed) == "First, the unpaid interest on Mar 20")
		#expect(words.line(typed) == "Brings the loan's unpaid interest up to what you entered")
		#expect(words.revised(InterestRevision(end: "2026-03-20", recorded: 9_000, now: 8_500, unpaidId: "u1")) == "The unpaid interest entry on Mar 20 is now 85.00")
		#expect(words.revised(InterestRevision(end: "2026-03-20", recorded: 9_000, now: 8_500)) == "March's interest now comes to 85.00")
		#expect(words.added(typed, on: "2026-03-22") == "Added the unpaid interest on Mar 22", "the day they chose for it")
		#expect(words.added(march, on: "2026-03-22") == "Added March's interest")
	}

	@Test func itReadsAsAnExactFigureAndNotAsOurEstimate() {
		#expect(!typed.isEstimate && march.isEstimate, "what the row draws \"about\" before")
		#expect(words.spoken(typed, after: nil) == "Unpaid interest on Mar 20, 90.00, Brings the loan's unpaid interest up to what you entered")
		#expect(words.spoken(march, after: typed).hasSuffix(", after the unpaid interest on Mar 20"))
		#expect(words.spoken(typed, after: march).hasSuffix(", after March's"))
	}

	@Test func whatThereIsToKnowFirstReplacesItsLine() {
		var entry = typed
		entry.mayBePaid = InterestMayBePaid(paid: 2_000, left: 7_000)
		#expect(words.line(entry) == "Later payments may already include 20.00 of this as interest, leaving 70.00 to record.")
		entry.reconciledPast = "2026-04-02"
		#expect(words.line(entry) == "You've reconciled past Apr 2, so this may already be in your balance.")
		entry.candidate = InterestCandidate(transactionId: "t", payee: "Harbor Credit Union", amount: 9_000, date: "2026-03-21")
		#expect(words.title(entry) == "Is this the unpaid interest on Mar 20?" && words.line(entry).hasPrefix("Harbor Credit Union, "))
	}

	@Test func aListOfChangesSaysWhichRowItIs() {
		func figure(_ date: String, _ amount: Int64) -> InterestFigure { InterestFigure(date: date, amount: amount, isUnpaid: true) }
		#expect(words.spoken(figure("2026-03-20", 9_000)) == "March 20, 2026, unpaid interest, 90.00")
		#expect(words.spoken(InterestChange(was: figure("2026-03-20", 9_000), now: figure("2026-03-20", 8_500))) == "March 20, 2026, unpaid interest, 90.00, changes to 85.00")
		#expect(words.spoken(InterestChange(was: figure("2026-03-20", 9_000), now: figure("2026-03-22", 9_000))) == "March 20, 2026, unpaid interest, 90.00, moves to March 22, 2026")
	}

	@Test func aKeptRowSaysWhatItIsAndWhyItStays() {
		func kept(_ isUnpaid: Bool, _ reason: InterestKeptReason) -> InterestKept {
			InterestKept(entry: InterestFigure(date: "2026-03-20", amount: 9_000, isUnpaid: isUnpaid), reason: reason)
		}
		#expect([.cleared, .reconciled, .ownAmount].map { InterestWords.kept(kept(true, $0)) } == ["Unpaid interest, cleared", "Unpaid interest, reconciled", "Unpaid interest, amount you entered"])
		#expect([.cleared, .reconciled, .ownAmount].map { InterestWords.kept(kept(false, $0)) } == ["Cleared", "Reconciled", "Amount you entered"])
		#expect(words.spoken(kept(true, .cleared)) == "March 20, 2026, unpaid interest, 90.00, cleared")
	}

	@Test func loanDetailsSaysWhichDayAndHowMuchIsMissing() {
		func caption(_ interest: Int64, about: String?, neverPaid: String? = nil) -> String {
			words.unpaidCaption(LoanUnpaidInBalance(interest: interest, more: nil, neverPaid: neverPaid, about: about))
		}
		#expect(caption(5_649, about: "2026-03-20") == "From your statement, after the payment on Mar 20. 56.49 is already in the balance.")
		#expect(caption(0, about: "2026-03-20") == "From your statement, after the payment on Mar 20.")
		#expect(caption(5_649, about: "2026-03-20", neverPaid: "2026-03-20") == "From your statement, on Mar 20. 56.49 is already in the balance.")
		#expect(
			words.unpaidShort(LoanUnpaidShort(amount: 1_200, entryDate: "2026-03-20"))
				== "Your figure is 12.00 more than this loan holds. To add the difference, change the unpaid interest entry on Mar 20 in the register."
		)
	}

	@Test func aToastNeverCountsItAsAMonth() {
		func says(_ effect: InterestEffect) -> String { AppClock.$override.withValue(AppClock(day: "2026-04-10")) { InterestNews(step: 1, effect: effect).message } }
		let alone = InterestAdded(entries: 1, months: 0, month: nil, unpaidOn: ["2026-03-20"])
		#expect(says(.added(alone)) == "Added the unpaid interest on Mar 20" && says(.changed(alone)) == "Changed the unpaid interest on Mar 20")
		let withOneMonth = InterestAdded(entries: 2, months: 1, month: "2026-03-31", unpaidOn: ["2026-03-20"])
		#expect(says(.added(withOneMonth)) == "Added 2 interest entries", "the month isn't all it added")
		let twoOfThem = InterestAdded(entries: 4, months: 2, month: nil, unpaidOn: ["2026-02-20", "2026-03-20"])
		#expect(says(.added(twoOfThem)) == "Added 4 interest entries" && says(.changed(twoOfThem)) == "Changed 4 interest entries")
	}

	@Test func addingThemAllSaysHowManyEntriesThereWere() async throws {
		let session = UnpaidEntrySession()
		let workspace = WorkspaceModel(library: UnpaidEntryLibrary(session: session), format: MoneyFormat())
		await workspace.openDocument(session.file)
		try #require(workspace.phase == .open)
		let added = await InterestAnswers(workspace: workspace).addAll(in: "carloan", count: InterestAdded(entries: 2, months: 1, month: "2026-03-31", unpaidOn: ["2026-03-20"]))
		#expect(added?.message == "Added 2 interest entries")
		await workspace.closeBudget()
	}

	@Test func movingItsPaymentSaysWhereItWent() {
		AppClock.$override.withValue(AppClock(day: "2026-04-10")) {
			#expect(InterestNews(step: 1, effect: .movedUnpaid(to: "2026-03-22")).message == "Moved the unpaid interest to Mar 22")
			#expect(InterestNews(step: 1, effect: .movedUnpaid(to: "2024-12-31")).message == "Moved the unpaid interest to \(DatePreferences.text(civil: "2024-12-31"))")
		}
	}

	/// Two rows with one identity would swap focus and buttons.
	@Test func entriesOnOneDateAreToldApart() {
		var other = typed
		other.unpaidId = "u2"
		#expect(Set([typed.id, other.id, march.id]).count == 3 && march.id == "carloan.2026-03-20")
		let revisions = [nil, "u1", "u2"].map { InterestRevision(end: "2026-03-20", recorded: 9_000, now: 8_500, unpaidId: $0) }
		#expect(Set(revisions.map(\.id)).count == 3 && revisions[0].id == "revised.2026-03-20")
	}

	@Test func leavingMonthsOutNeverLeavesItOut() {
		let page = AccountInterest(
			home: .loan, isOn: true, rate: nil, nextRate: nil, finding: nil, waiting: [march, typed], canAdd: InterestAdded(entries: 2, months: 1, month: nil),
			revised: [
				InterestRevision(end: "2026-03-20", recorded: 6_707, now: 6_000), InterestRevision(end: "2026-03-20", recorded: 9_000, now: 8_500, unpaidId: "u1")
			],
			hidden: InterestHidden(ends: ["2026-03-20"], count: 1, total: 6_707, rates: []),
			hiddenRevised: InterestHiddenRevisions(ends: ["2026-03-20"], count: 1, recorded: 6_707, now: 6_000), comparison: nil, savings: nil, loan: nil
		)
		#expect(page.waitingRows(all: false).map(\.id) == ["rest", typed.id])
		#expect(page.revisedRows(all: false).map(\.id) == ["revised.rest", "revised.2026-03-20.u1"])
		#expect(page.waitingRows(all: true).count == 2)
	}

	@Test func everyAnswerNamesTheEntryItIsAbout() async throws {
		let session = UnpaidEntrySession()
		let workspace = WorkspaceModel(library: UnpaidEntryLibrary(session: session), format: MoneyFormat())
		await workspace.openDocument(session.file)
		try #require(workspace.phase == .open)
		let answers = InterestAnswers(workspace: workspace)
		var asked = typed
		asked.candidate = InterestCandidate(transactionId: "t", payee: nil, amount: 9_000, date: "2026-03-21")
		let revision = InterestRevision(end: "2026-03-20", recorded: 9_000, now: 8_500, unpaidId: "u1")
		#expect(await answers.add(typed) != nil)
		#expect(await answers.add(typed, amount: 8_800, on: "2026-03-22") != nil)
		#expect(await answers.skip(typed))
		#expect(await answers.confirm(asked))
		#expect(await answers.keep(revision, in: "carloan"))
		#expect(await answers.useNew(revision, in: "carloan"))
		#expect(await answers.skip(march))
		#expect(session.answers == [
			.add(accountId: "carloan", end: "2026-03-20", unpaidId: "u1"), .addOwn(accountId: "carloan", end: "2026-03-20", date: "2026-03-22", amount: 8_800, unpaidId: "u1"),
			.skip(accountId: "carloan", end: "2026-03-20", unpaidId: "u1"), .confirm(accountId: "carloan", end: "2026-03-20", transactionId: "t", unpaidId: "u1"),
			.keep(accountId: "carloan", end: "2026-03-20", unpaidId: "u1"), .useNew(accountId: "carloan", end: "2026-03-20", unpaidId: "u1"),
			.skip(accountId: "carloan", end: "2026-03-20", unpaidId: nil)
		])
		await workspace.closeBudget()
	}

	@Test func aBanksLineNamesItByItsDate() {
		let line = ImportInterest(start: "2026-03-20", end: "2026-03-20", figure: .missing, estimate: -9_000, existing: nil, asks: true, unpaidId: "u1")
		#expect(words.isWaiting(typed) == "The unpaid interest entry on Mar 20, 90.00, is waiting.")
		#expect(words.isWaiting(march) == "March's interest, about 67.07, is waiting.")
		#expect(words.comesTo(line, -9_000) == "The unpaid interest entry on Mar 20 is 90.00.")
		#expect(words.addAs(line) == "Add as the Unpaid Interest on Mar 20" && words.name(line) == "Unpaid interest on Mar 20")
		#expect(words.alreadyFromBank(line) == "The unpaid interest entry on Mar 20 already has your bank's figure.")
		let months = ImportInterest(start: "2026-03-01", end: "2026-03-20", figure: .banks, estimate: nil, existing: nil, asks: false)
		#expect(words.alreadyFromBank(months) == "March already has interest from your bank.")
	}

	/// A file has a loan's interest below zero.
	@Test func theChoicesNameAmountsWithoutASign() {
		func choices(_ figure: ImportInterestFigure, sign: Int64, unpaidID: String?) -> [String] {
			let entered = ImportExistingRow(transactionId: "ours", date: "2026-03-20", amount: sign * 7_800, payee: nil, notes: nil, reconciled: false)
			let row = ImportPreviewRow(
				index: 0, date: "2026-03-21", amount: sign * 9_000, payee: nil, notes: nil, splitLines: 0,
				status: .interest(interest: ImportInterest(start: "2026-03-01", end: "2026-03-20", figure: figure, estimate: nil, existing: entered, asks: true, unpaidId: unpaidID)),
				defaultAction: .skip, allowedActions: [.skip, .add, .attach, .asInterest]
			)
			return row.interestChoices.map { words.choice($0, for: row) }
		}
		for unpaidID in [nil, "u1"] {
			for sign: Int64 in [-1, 1] {
				#expect(choices(.estimate, sign: sign, unpaidID: unpaidID) == ["Use 90.00", "Keep 78.00", "Add both"])
				#expect(choices(.own, sign: sign, unpaidID: unpaidID) == ["Keep 78.00", "Use 90.00", "Add both"])
			}
		}
	}

	/// The period that ends that day and the typed figure each have their own line.
	@Test func aBanksLineFindsTheEntryItIsAbout() async throws {
		let session = UnpaidEntrySession()
		session.waiting = [typed, march]
		let workspace = WorkspaceModel(library: UnpaidEntryLibrary(session: session), format: MoneyFormat())
		await workspace.openDocument(session.file)
		await workspace.refresh()
		func line(_ unpaidID: String?) -> ImportInterest {
			ImportInterest(start: "2026-03-01", end: "2026-03-20", figure: .missing, estimate: nil, existing: nil, asks: true, unpaidId: unpaidID)
		}
		#expect(workspace.waitingInterest("carloan", for: line(nil)) == march)
		#expect(workspace.waitingInterest("carloan", for: line("u1")) == typed)
		#expect(workspace.waitingInterest("carloan", for: line("u2")) == nil && workspace.waitingInterest("carloan", for: nil) == nil)
		await workspace.closeBudget()
	}
}

private final class UnpaidEntrySession: BudgetSession, @unchecked Sendable {
	let canExport = true
	let file = URL(filePath: "/tmp/Household.veritas")
	@Guarded var answers: [InterestCommand] = []
	@Guarded var waiting: [InterestEntry] = []

	func overview() async throws -> BudgetOverview { BudgetOverview(name: "Household", document: file, readOnly: nil, accountGroups: []) }
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {
		if case .interest(let answer, _, _, _) = command { answers.append(answer) }
	}
	func interestOverview(today: String) async throws -> InterestOverview {
		InterestOverview(
			accounts: [AccountInterestWaiting(accountId: "carloan", waiting: waiting, question: nil, balanceDue: nil, rateCheck: nil)], waiting: UInt32(waiting.count),
			canAdd: InterestAdded(entries: 0, months: 0, month: nil), savings: []
		)
	}
}

private struct UnpaidEntryLibrary: BudgetLibrary {
	let session: UnpaidEntrySession
	func newBudgetDirectory() -> URL { session.file }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}
