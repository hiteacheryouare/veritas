import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasDesign
import VeritasKit
@testable import VeritasMacUI

/// The stub budget in one interest state, on a day after its last row, and the screens that show it.
@MainActor
enum InterestScreens {
	static let day = "2026-11-10"
	/// The page the smallest window leaves, and one between it and the default.
	static let widths = [ClippedTextTests.pageWidth, 1_000 - Size.sidebar - 1]

	/// The pages those windows leave under a 52 pt toolbar. A page has to work in this height, so nothing here lets it grow.
	static let smallest = CGSize(width: ClippedTextTests.pageWidth, height: WorkspaceWindow.minimumSize.height - 52)
	static let usual = CGSize(width: 1_280 - Size.sidebar - 1, height: 800 - 52)

	static func on<T>(_ body: () async throws -> T) async rethrows -> T {
		try await AppClock.$override.withValue(AppClock(day: day), operation: body)
	}

	static func workspace(_ scene: StubInterest.Scene, readOnly: ReadOnlyKind? = nil) async throws -> WorkspaceModel {
		var library = StubLibrary(readOnly: readOnly, importError: nil)
		library.interest = scene
		let workspace = WorkspaceModel(library: library, localSettings: InMemoryBudgetSettings(), format: MoneyFormat(), preferences: InMemoryDefaults())
		await workspace.reopen(document: StubLaunch.budgetDocument)
		try #require(workspace.phase == .open)
		return workspace
	}

	static func isLoan(_ scene: StubInterest.Scene) -> Bool {
		[.notPaying, .notCharged, .stopped, .stillPaying, .payingAgain, .whole, .overpaid, .partlyPaid, .allPaid].contains(scene) || isUnpaid(scene)
	}

	/// Unpaid interest someone typed from the loan's statement.
	static func isUnpaid(_ scene: StubInterest.Scene) -> Bool {
		[.unpaidWaiting, .unpaidMayBeThere, .unpaidReconciledPast, .unpaidPartlyPaid, .unpaidChanged, .unpaidBooked].contains(scene)
	}

	static func account(_ scene: StubInterest.Scene) -> String { isLoan(scene) ? "carloan" : "savings" }

	static func page(_ workspace: WorkspaceModel, _ account: String) async -> AccountInterestModel {
		let model = AccountInterestModel(workspace: workspace, accountID: account)
		await model.load()
		return model
	}

	static func detail(_ workspace: WorkspaceModel, _ account: String) async throws -> AccountDetail {
		let accounts = AccountsModel(workspace: workspace)
		await accounts.load()
		return try #require(accounts.account(account))
	}

	/// Moving savings on budget, with interest that becomes income.
	static func flip(_ workspace: WorkspaceModel) -> OffBudgetFlipConfirm {
		OffBudgetFlipConfirm(
			OffBudgetFlipPreview(
				accountId: "savings", accountName: "Savings", toOffBudget: false, needsConfirm: true, rowsChanged: 4,
				changes: [OffBudgetFlipChange(transfer: true, outcome: .budgetTransfers, rows: 4, amount: 85_000)], envelopeEntries: 0, envelopeAmount: 0,
				interest: OffBudgetFlipInterest(rows: 3, amount: 9_236, categoryId: nil), month: VeritasCore.Month(year: 2026, month: 10), effects: []
			),
			format: workspace.format
		)
	}

	static let importRows: [(name: String, row: ImportPreviewRow, waits: Bool)] = {
		let entered = ImportExistingRow(transactionId: "ours", date: "2026-10-31", amount: 3_123, payee: nil, notes: nil, reconciled: false)
		func row(_ figure: ImportInterestFigure, existing: ImportExistingRow?, asks: Bool, estimate: Int64? = nil, _ actions: [ImportRowAction]) -> ImportPreviewRow {
			ImportPreviewRow(
				index: 0, date: "2026-10-31", amount: 3_110, payee: "Interest payment", notes: nil, splitLines: 0,
				status: .interest(interest: ImportInterest(start: "2026-10-01", end: "2026-10-31", figure: figure, estimate: estimate, existing: existing, asks: asks)),
				defaultAction: actions[0], allowedActions: actions
			)
		}
		return [
			("waiting", row(.missing, existing: nil, asks: true, [.asInterest, .add, .skip]), true),
			("missing", row(.missing, existing: nil, asks: true, estimate: 3_123, [.asInterest, .add, .skip]), false),
			("estimate", row(.estimate, existing: entered, asks: true, [.asInterest, .attach, .add, .skip]), false),
			("own", row(.own, existing: entered, asks: true, [.attach, .asInterest, .add, .skip]), false),
			("locked", row(.locked, existing: entered, asks: true, [.attach, .add, .skip]), false),
			("banks", row(.banks, existing: entered, asks: false, [.add, .skip]), false)
		]
	}()

	/// The same for a loan's line that may be the unpaid interest someone typed.
	private static let unpaidImportRows: [(name: String, row: ImportPreviewRow, waits: Bool)] = {
		let entered = ImportExistingRow(transactionId: "ours", date: "2026-10-12", amount: -7_800, payee: nil, notes: nil, reconciled: false)
		func row(_ figure: ImportInterestFigure, existing: ImportExistingRow?, asks: Bool = true, _ actions: [ImportRowAction]) -> ImportPreviewRow {
			ImportPreviewRow(
				index: 0, date: "2026-10-14", amount: -9_000, payee: "Interest charge", notes: nil, splitLines: 0,
				status: .interest(interest: ImportInterest(
					start: "2026-10-12", end: "2026-10-12", figure: figure, estimate: existing == nil ? -9_000 : nil, existing: existing, asks: asks, unpaidId: "unpaid"
				)),
				defaultAction: actions[0], allowedActions: actions
			)
		}
		return [
			("unpaid-waiting", row(.missing, existing: nil, [.asInterest, .add, .skip]), true),
			("unpaid-missing", row(.missing, existing: nil, [.asInterest, .add, .skip]), false),
			("unpaid-own", row(.own, existing: entered, [.attach, .asInterest, .add, .skip]), false),
			("unpaid-banks", row(.banks, existing: entered, asks: false, [.add, .skip]), false)
		]
	}()

	static func importChoices(_ workspace: WorkspaceModel) async throws -> some View {
		let waiting = await page(workspace, "savings").waiting.last
		let typed = await page(try await self.workspace(.unpaidWaiting), "carloan").waiting.first { $0.unpaidId != nil }
		let words = InterestWords(workspace)
		return VStack(alignment: .leading, spacing: Spacing.s4) {
			ForEach(importRows + unpaidImportRows, id: \.name) { shown in
				InterestChoiceRows(
					row: shown.row, title: "Interest payment", words: words, waiting: shown.waits ? shown.row.interest?.unpaidId == nil ? waiting : typed : nil, chosen: shown.row.defaultAction, choose: { _ in },
					identifier: "import.interest.\(shown.name)"
				)
			}
		}
	}

	private static func askedAboutARate(on page: AccountInterestModel) async throws -> RateEditorModel {
		let editor = page.rateEditor()
		editor.rateText = "425"
		try #require(await !editor.save() && editor.rateWarning != nil)
		return editor
	}

	static func updateValues(_ workspace: WorkspaceModel) async -> UpdateAllValuesModel {
		let model = UpdateAllValuesModel(workspace: workspace)
		await model.load()
		return model
	}

	/// 100.00 to the car loan, all typed as interest that is in its balance already.
	static func moveCountedTwice(later: [LaterInterest] = []) async throws -> (WorkspaceModel, MoveMoneyModel) {
		let workspace = try await alreadyAdded(later: later)
		let pay = MoveMoneyModel(workspace: workspace, fromID: "checking")
		await pay.load()
		pay.toID = "carloan"
		pay.typeAmount("100.00")
		await pay.refreshPreview()
		pay.interest.type("100.00")
		await pay.refreshPreview()
		pay.interestCategoryID = nil
		return (workspace, pay)
	}

	/// 100.00 to the car loan while nobody pays it, 42.48 of interest having built since the last we added.
	static func moveWhileAdding(typing interest: String) async throws -> MoveMoneyModel {
		let pay = MoveMoneyModel(workspace: try await workspace(.notPaying), fromID: "checking")
		await pay.load()
		pay.toID = "carloan"
		pay.typeAmount("100.00")
		await pay.refreshPreview()
		pay.interest.type(interest)
		pay.interestCategoryID = "interest"
		await pay.refreshPreview()
		try #require(pay.loan?.due?.blank == .added)
		return pay
	}

	/// The car loan's bill with 60.00 typed as interest that is in its balance already, and 40.00 for a mortgage it also pays.
	static func billCountedTwice(later: [LaterInterest] = [], onTwoLoans: Bool = false) async throws -> (BillsModel, BillPayModel) {
		let workspace = try await alreadyAdded(later: later)
		if onTwoLoans { _ = await workspace.report { try await ($0 as? StubSession)?.addSecondLoan() } }
		let model = BillsModel(workspace: workspace)
		await model.load()
		let pay = BillPayModel(card: try #require(model.card("car")), model: model)
		await pay.refresh()
		try #require(pay.lines.first { $0.value.part == .interest }?.field).type("60.00")
		if onTwoLoans { try #require(pay.sections.last?.lines.first { $0.value.part == .interest }?.field).type("40.00") }
		await pay.refresh()
		try #require(pay.countedTwice.count == (onTwoLoans ? 2 : 1) && pay.canUseNewInterest)
		return (model, pay)
	}

	private static func alreadyAdded(later: [LaterInterest]) async throws -> WorkspaceModel {
		let workspace = try await workspace(.plain)
		_ = await workspace.report { session in
			let store = (session as? StubSession)?.interestStore
			store?.alreadyAdded = 24_618
			store?.laterPayments = later
		}
		return workspace
	}

	static let overlap = LoanStretchOverlap(transactionId: "car-payment", date: "2026-06-12", interest: 5_000, built: 2_140, countedTwice: 2_860)

	/// A long list that a changed loan refused, with the message the core gives.
	static func refusedReview(alreadyRefused: Bool = true) async throws -> InterestReview {
		let workspace = try await workspace(.plain), many = try #require(reviews.first { $0.name == "many" }).changes
		_ = await workspace.report { session in
			let store = (session as? StubSession)?.interestStore
			store?.listed = many
			store?.refusal = "This loan changed while the list was open, so we saved nothing. The list now shows what happens if you go ahead."
		}
		let stretch = LoanStretch(from: "2021-01-01", until: nil, chargedFrom: nil, reason: .notPaying)
		let review = InterestReview(workspace: workspace, command: .setStretch(accountId: "carloan", old: nil, stretch: stretch, toPrincipal: nil), way: .save, accountName: "Car loan", changes: many)
		if alreadyRefused { try #require(await !review.save() && review.problem != nil && review.changes == many) }
		return review
	}

	/// Keeping a payment whole, as it asks: with entries to add, with none due yet, and after the figures changed.
	static func keepingWhole() async throws -> [(name: String, model: AccountInterestModel)] {
		var asked: [(String, AccountInterestModel)] = []
		for (name, adds) in [("adds", LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 5_020)), ("nothing-due", nil), ("changed", LoanInterestToAdd(first: "2026-09-30", last: "2026-10-31", total: 9_840))] {
			let workspace = try await workspace(.whole), model = await page(workspace, "carloan")
			func adding(_ adds: LoanInterestToAdd?) async {
				_ = await workspace.report { session in
					let store = (session as? StubSession)?.interestStore
					store?.listed = nil
					store?.onlyAdds = adds
				}
			}
			await adding(name == "changed" ? LoanInterestToAdd(first: "2026-10-31", last: "2026-10-31", total: 5_020) : adds)
			await model.answers.askToKeepWhole(try #require(model.loan?.wholePayment), in: "carloan")
			let first = try #require(model.answers.keeping)
			if name == "changed" {
				await adding(adds)
				try #require(await !model.answers.keepWhole(first))
			}
			let keeping = try #require(model.answers.keeping)
			try #require(keeping.adds == adds && keeping.hasChanged == (name == "changed"))
			asked.append((name, model))
		}
		return asked
	}

	static let reviews: [(name: String, way: InterestReview.Way, changes: InterestChanges)] = {
		func figure(_ date: String, _ amount: Int64) -> InterestFigure { InterestFigure(date: date, amount: amount) }
		func unpaid(_ date: String, _ amount: Int64) -> InterestFigure { InterestFigure(date: date, amount: amount, isUnpaid: true) }
		func changed(_ rows: [InterestChange], net: Int64) -> InterestChanges { InterestChanges(changed: rows, added: [], removed: [], kept: [], net: net, payments: []) }
		let months = (0..<60).map { index -> InterestChange in
			let date = "\(2021 + index / 12)-\(String(format: "%02d", index % 12 + 1))-28"
			return InterestChange(was: figure(date, 6_707 + Int64(index)), now: figure(date, 4_471 + Int64(index)))
		}
		return [
			("one", .save, changed([InterestChange(was: figure("2025-11-30", 6_707), now: figure("2025-11-30", 4_471))], net: -2_236)),
			("every-kind", .useRate(6_800_000), StubInterest.everyKind),
			("many", .save, changed(months, net: -134_160)),
			("wide", .keepWhole, changed([InterestChange(was: figure("2025-12-31", 123_456_789), now: figure("2026-01-01", 234_567_890))], net: 111_111_101)),
			("deleting", .deleteStretch, StubInterest.withoutOctober),
			("unpaid", .save, InterestChanges(
				changed: [
					InterestChange(was: unpaid("2026-10-12", 9_000), now: unpaid("2026-10-12", 8_500)),
					InterestChange(was: figure("2026-10-31", 6_707), now: figure("2026-10-31", 4_471))
				],
				added: [unpaid("2026-08-12", 4_000)], removed: [unpaid("2026-09-12", 1_200)], kept: [
					InterestKept(entry: unpaid("2026-07-12", 2_000), reason: .cleared), InterestKept(entry: unpaid("2026-06-12", 1_500), reason: .ownAmount)
				],
				net: 64, payments: []
			))
		]
	}()

	/// The dialogs alone, at the size each opens in.
	static func takeovers() async throws -> [(name: String, size: TakeoverSize, view: AnyView)] {
		try await dialogs().filter { !$0.name.contains("popover") }.map { ($0.name, $0.width == TakeoverSize.small.width ? .small : .medium, $0.view) }
	}

	/// Every dialog and popover about interest, at the width it opens at.
	static func dialogs() async throws -> [(name: String, width: CGFloat, view: AnyView)] {
		let small = TakeoverSize.small.width, medium = TakeoverSize.medium.width
		var dialogs: [(String, CGFloat, AnyView)] = []
		func sheet(_ name: String, _ found: InterestSheet?) throws {
			switch try #require(found, "\(name) opens") {
			case .rates(let model): dialogs.append((name, medium, AnyView(InterestRatesSheet(model: model))))
			case .savings(let model): dialogs.append((name, small, AnyView(SavingsInterestSheet(model: model) {})))
			case .loanDetails(let model): dialogs.append((name, small, AnyView(LoanDetailsSheet(model: model) {})))
			case .findRate(let model): dialogs.append((name, small, AnyView(FindRateSheet(model: model, chooseEnvelope: { _ in }) {})))
			}
		}

		let waiting = try await workspace(.waiting)
		let savings = try await detail(waiting, "savings"), loan = try await detail(waiting, "carloan")
		let page = await page(waiting, "savings"), entry = try #require(page.waiting.first)
		dialogs.append(("amount-popover", Size.popover, AnyView(InterestAmountPopover(entry: entry, answers: page.answers, close: {}) { _ in })))
		let typed = await self.page(try await workspace(.unpaidWaiting), "carloan")
		let typedEntry = try #require(typed.waiting.first { $0.unpaidId != nil })
		dialogs.append(("amount-popover-unpaid", Size.popover, AnyView(InterestAmountPopover(entry: typedEntry, answers: typed.answers, close: {}) { _ in })))
		let rate = page.rateEditor()
		dialogs.append(("rate-popover", Size.popover, AnyView(RatePopover(model: rate, allRates: {}) {})))
		let loanPage = await self.page(waiting, "carloan"), loanRate = loanPage.rateEditor()
		dialogs.append(("rate-popover-loan", Size.popover, AnyView(RatePopover(model: loanRate, allRates: {}) {})))
		try sheet("savings", await InterestSheet.settings(for: savings, in: waiting))
		try sheet("rates-savings", .rates(page.rates(named: savings.name)))
		try sheet("rates-loan", .rates(loanPage.rates(named: loan.name)))

		let form = SavingsInterestForm(
			interest: SavingsInterest(isOn: true, posting: .askMe, arrives: .everyMonth, compounds: .everyDay, lastArrived: nil, categoryId: nil, rate: nil), interestDay: 31, hasRate: false
		)
		let new = SavingsInterestModel(workspace: waiting, accountID: "savings", accountName: savings.name, form: form, isOnBudget: true)
		await new.load()
		dialogs.append(("savings-new", small, AnyView(SavingsInterestSheet(model: new) {})))

		for (name, scene, opening) in [("paying", .plain, .asIs), ("stopping", .plain, .notPaying), ("not-paying", .notPaying, .asIs), ("not-charged", .notCharged, .asIs), ("paying-again", .payingAgain, .payingAgain(date: "2026-11-05"))] as [(String, StubInterest.Scene, LoanDetailsModel.Opening)] {
			let model = LoanDetailsModel(workspace: try await workspace(scene), accountID: "carloan", accountName: loan.name, opening: opening)
			await model.load()
			try #require(model.form != nil)
			dialogs.append(("loan-details-\(name)", small, AnyView(LoanDetailsSheet(model: model) {})))
			guard opening == .notPaying else { continue }
			try #require(model.preview?.adds != nil, "stopping adds months")
			let included = LoanDetailsModel(workspace: try await workspace(scene), accountID: "carloan", accountName: loan.name, opening: opening)
			await included.load()
			included.includesInterest = true
			await included.refreshPreview()
			dialogs.append(("loan-details-\(name)-included", small, AnyView(LoanDetailsSheet(model: included) {})))
		}

		let first = FindRateModel(workspace: waiting, accountID: "savings", accountName: savings.name, isLoan: false, balance: savings.total, finding: nil)
		await first.loadAskDate()
		dialogs.append(("find-rate-first", small, AnyView(FindRateSheet(model: first, chooseEnvelope: { _ in }) {})))
		let due = try await workspace(.balanceDue)
		let second = FindRateModel(workspace: due, accountID: "savings", accountName: savings.name, isLoan: false, balance: savings.total, finding: await self.page(due, "savings").interest?.finding)
		second.balance.type("8,451.23")
		await second.fillInterest()
		dialogs.append(("find-rate-second", small, AnyView(FindRateSheet(model: second, chooseEnvelope: { _ in }) {})))
		let answer = FindRateModel(workspace: due, accountID: "savings", accountName: savings.name, isLoan: false, balance: savings.total, finding: await self.page(due, "savings").interest?.finding)
		answer.balance.type("8,451.23")
		await answer.workOut()
		try #require(answer.found != nil, "\(answer.problem ?? "")")
		dialogs.append(("find-rate-answer", small, AnyView(FindRateSheet(model: answer, chooseEnvelope: { _ in }) {})))
		let adding = try await workspace(.balanceDue)
		_ = await adding.report { ($0 as? StubSession)?.interestStore.onlyAdds = LoanInterestToAdd(first: "2026-09-30", last: "2026-10-31", total: 8_040) }
		let using = FindRateModel(workspace: adding, accountID: "carloan", accountName: loan.name, isLoan: true, balance: 900_000, finding: await self.page(adding, "savings").interest?.finding)
		using.balance.type("9,040.00")
		await using.workOut()
		try #require(using.adds != nil, "\(using.problem ?? "")")
		dialogs.append(("find-rate-answer-adds", small, AnyView(FindRateSheet(model: using, chooseEnvelope: { _ in }) {})))

		let values = await updateValues(waiting)
		try #require(!values.rates.isEmpty)
		dialogs.append(("update-values", medium, AnyView(UpdateAllValuesSheet(model: values))))

		let accounts = AccountsModel(workspace: waiting)
		await accounts.load()
		dialogs.append(("close-waiting", small, AnyView(CloseAccountSheet(model: accounts, account: savings, workspace: waiting))))
		dialogs.append(("flip-waiting", medium, AnyView(OffBudgetFlipSheet(model: accounts, confirm: OffBudgetFlipConfirm(waitingOn: savings)))))
		dialogs.append(("new-account-savings", small, AnyView(NewAccountSheet(model: accounts, kind: .savings))))
		dialogs.append(("new-account-loan", small, AnyView(NewAccountSheet(model: accounts, kind: .personalLoan))))
		let charge = TransactionEditorModel(workspace: waiting, accountID: loan.id)
		await charge.load()
		charge.typePayee("Interest charge")
		charge.typeAmount("42.00")
		await charge.refreshCounted()
		try #require(charge.countedElsewhere == .inPayments)
		dialogs.append(("transaction-counted-twice", TakeoverSize.medium.width, AnyView(TransactionSheet(model: charge))))
		let answered = try await workspace(.changed)
		let settled = AccountsModel(workspace: answered)
		await settled.load()
		dialogs.append(("close-final", small, AnyView(CloseAccountSheet(model: settled, account: savings, workspace: answered, destination: "checking"))))
		dialogs.append(("flip", medium, AnyView(OffBudgetFlipSheet(model: settled, confirm: flip(answered)))))

		let whole = try await workspace(.whole)
		let payment = try #require(await self.page(whole, "carloan").loan?.wholePayment)
		let row = try #require(await whole.report { try await $0.registerRow(payment.transactionId) })
		let split = MoveMoneyModel(workspace: whole, fromID: "carloan", editing: row, splitting: payment)
		await split.load()
		await split.refreshPreview()
		dialogs.append(("split-payment", medium, AnyView(MoveMoneySheet(model: split))))

		for isCleared in [false, true] {
			let changed = try await workspace(.notPaying)
			_ = await changed.report { ($0 as? StubSession)?.interestStore.isOctoberCleared = isCleared }
			let model = LoanDetailsModel(workspace: changed, accountID: "carloan", accountName: loan.name)
			await model.load()
			model.paymentDay = 20
			await model.refreshPreview()
			try #require((model.refusal != nil) == isCleared && model.hasChanges == !isCleared)
			dialogs.append(("loan-details-\(isCleared ? "refused" : "changes")", small, AnyView(LoanDetailsSheet(model: model) {})))
		}

		let early = LoanDetailsModel(workspace: waiting, accountID: "carloan", accountName: loan.name)
		await early.load()
		early.lastPayment = CivilDate.date("2026-09-30")
		await early.refreshPreview()
		try #require(early.lastPaymentProblem != nil)
		dialogs.append(("loan-details-last-payment-refused", small, AnyView(LoanDetailsSheet(model: early) {})))

		let lower = LoanDetailsModel(workspace: waiting, accountID: "carloan", accountName: loan.name)
		await lower.load()
		lower.unpaid.type("50.00")
		await lower.settleUnpaid()
		try #require(lower.unpaidLower == 649)
		dialogs.append(("loan-details-unpaid-lower-open", small, AnyView(LoanDetailsSheet(model: lower) {})))

		let short = LoanDetailsModel(workspace: try await workspace(.unpaidBooked), accountID: "carloan", accountName: loan.name)
		await short.load()
		short.unpaid.type("90.00")
		await short.settleUnpaid()
		try #require(short.unpaidShort?.amount == 1_200 && short.unpaidLower == nil)
		dialogs.append(("loan-details-unpaid-short-open", small, AnyView(LoanDetailsSheet(model: short) {})))

		dialogs.append(("rate-popover-loan-asks", Size.popover, AnyView(RatePopover(model: try await askedAboutARate(on: loanPage), allRates: {}) {})))
		let asksTwice = LoanDetailsModel(workspace: try await workspace(.notCharged), accountID: "carloan", accountName: loan.name)
		await asksTwice.load()
		asksTwice.isPaying = true
		asksTwice.rateText = "425"
		asksTwice.unpaid.type("50.00")
		try #require(await !asksTwice.save() && asksTwice.rateWarning != nil && asksTwice.unpaidLower == 649)
		dialogs.append(("loan-details-rate-asks-open", small, AnyView(LoanDetailsSheet(model: asksTwice) {})))
		let terms = LoanTermsModel(workspace: waiting)
		terms.rateText = "425"
		try #require(await terms.terms() == nil && terms.rateWarning != nil)
		dialogs.append(("new-account-loan-rate-asks", small, AnyView(LoanTermsRows(terms: terms).padding(Spacing.s4))))
		let asking = await updateValues(waiting)
		try #require(asking.rates.first).text = "425"
		try #require(await !asking.save() && !asking.rateWarnings.isEmpty)
		dialogs.append(("update-values-rate-asks", medium, AnyView(UpdateAllValuesSheet(model: asking))))
		let highest = try await workspace(.balanceDue)
		_ = await highest.report { ($0 as? StubSession)?.interestStore.found = FoundInterestRate(rateE8: 142_500_000, basis: .interestRate, method: .daily, isHigh: true) }
		let above = FindRateModel(workspace: highest, accountID: "carloan", accountName: loan.name, isLoan: true, balance: 900_000, finding: await self.page(highest, "savings").interest?.finding)
		above.balance.type("9,940.00")
		await above.workOut()
		try #require(await !above.use() && above.rateWarning != nil, "\(above.problem ?? "")")
		dialogs.append(("find-rate-answer-asks", small, AnyView(FindRateSheet(model: above, chooseEnvelope: { _ in }) {})))

		for (name, way, changes) in reviews {
			let review = InterestReview(workspace: waiting, command: .stillPaying(accountId: "carloan"), way: way, accountName: loan.name, changes: changes)
			dialogs.append(("interest-changes-\(name)", medium, AnyView(InterestChangesSheet(review: review) {})))
		}

		dialogs.append(("interest-changes-refused", medium, AnyView(InterestChangesSheet(review: try await refusedReview()) {})))
		let wide = try #require(reviews.first { $0.name == "wide" })
		let stacked = InterestReview(workspace: waiting, command: .stillPaying(accountId: "carloan"), way: wide.way, accountName: "Harbor Credit Union home improvement loan for the lake house", changes: wide.changes)
		dialogs.append(("interest-changes-stacked", medium, AnyView(InterestChangesSheet(review: stacked) {})))

		for (name, adds, overlap) in [("", nil, nil), ("-adds", LoanInterestToAdd(first: "2026-06-30", last: "2026-08-31", total: 12_410), nil), ("-overlap", nil, Self.overlap)] as [(String, LoanInterestToAdd?, LoanStretchOverlap?)] {
			let workspace = try await workspace(.notPaying)
			_ = await workspace.report { session in
				let store = (session as? StubSession)?.interestStore
				store?.onlyAdds = adds
				store?.overlap = overlap
			}
			let rates = InterestRatesModel(workspace: workspace, accountID: "carloan", accountName: loan.name, isLoan: true, canForgive: true)
			await rates.load()
			let editor = rates.edit(try #require(rates.rates?.stretches.first))
			editor.until = try #require(CivilDate.date("2026-08-31"))
			if overlap != nil { try #require(await !rates.save(editor) && editor.overlap != nil) }
			await rates.refreshAdds(editor)
			dialogs.append(("stretch-popover\(name)", Size.popover, AnyView(StretchPopover(editor: editor, model: rates) {})))
		}

		let later = [LaterInterest(date: "2026-11-05", interest: 5_000), LaterInterest(date: "2026-11-08", interest: 4_820)]
		let (_, moving) = try await moveCountedTwice(later: later)
		moving.interestCategoryID = "interest"
		dialogs.append(("move-money-counted-twice", medium, AnyView(MoveMoneySheet(model: moving))))
		for (name, interest, twice) in [("blank", "", nil), ("within", "40.00", nil), ("above", "60.00", 1_752)] as [(String, String, Int64?)] {
			let adding = try await moveWhileAdding(typing: interest)
			try #require(adding.countedTwice?.amount == twice)
			dialogs.append(("move-money-adding-\(name)", medium, AnyView(MoveMoneySheet(model: adding))))
		}
		let (refusing, refused) = try await moveCountedTwice()
		refused.interest.type("")
		await refused.refreshPreview()
		_ = await refusing.report { ($0 as? StubSession)?.interestStore.refusal = "We couldn't link these, so nothing was saved. Reopen the budget and try again." }
		try #require(await !refused.save() && refused.problem != nil)
		dialogs.append(("move-money-refused", medium, AnyView(MoveMoneySheet(model: refused))))
		for payments in [[], later] {
			let (bills, pay) = try await billCountedTwice(later: payments)
			dialogs.append(("mark-paid-counted-twice\(payments.isEmpty ? "" : "-later")", medium, AnyView(BillPaySheet(pay: pay, model: bills))))
		}
		let (bills, both) = try await billCountedTwice(onTwoLoans: true)
		dialogs.append(("mark-paid-counted-twice-two-loans", medium, AnyView(BillPaySheet(pay: both, model: bills))))
		return dialogs.map { (name: $0.0, width: $0.1, view: $0.2) }
	}
}
