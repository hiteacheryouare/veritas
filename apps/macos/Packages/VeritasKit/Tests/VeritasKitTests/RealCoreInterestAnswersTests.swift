import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Someone types interest we already added, then picks an answer. The loan,
/// the envelopes, Net profit and the budget are read back after each one.
@MainActor
struct RealCoreInterestAnswersTests {
	private typealias Interest = RealCoreInterestTests

	enum Way: CaseIterable, Sendable { case moveMoney, billForOneLoan, billForTwoLoans }
	enum Answer: CaseIterable, Sendable { case keep, useNew }

	/// Two loans nobody paid in January and February, paid again from March 1.
	@MainActor
	private struct Household {
		let workspace: WorkspaceModel
		let everyday, van, study, principal, interest: String

		/// Fourteen days since February, on what was borrowed.
		static let newForVan = Int64((14 * 900_000 * 0.065 / 365).rounded())
		static let newForStudy = Int64((14 * 1_200_000 * 0.068 / 365.25).rounded())
		static let paidOn = "2025-03-15"

		static func open(_ workspace: WorkspaceModel, currency: String = "USD") async throws -> Household {
			let (everyday, van, study) = try await Interest.on("2025-01-01") {
				await workspace.createBudget(NewBudget(name: "Household", currencyCode: currency, numberStyle: .commaDot, accounts: [], hasRetirementPlan: false, hasHealthSavingsAccount: false))
				try #require(workspace.phase == .open, "\(String(describing: workspace.alert))")
				let accounts = AccountsModel(workspace: workspace)
				await accounts.load()
				try #require(await accounts.create(name: "Everyday", kind: .checking, startingBalance: 500_000))
				try #require(await accounts.create(name: "Van loan", kind: .loan, startingBalance: 900_000))
				try #require(await accounts.create(name: "Study loan", kind: .studentLoan, startingBalance: 1_200_000))
				let ids = try await Self.ids(workspace)
				let (everyday, van, study) = (try #require(ids["Everyday"]), try #require(ids["Van loan"]), try #require(ids["Study loan"]))
				for (name, id, rate) in [("Van loan", van, "6.5"), ("Study loan", study, "6.8")] {
					let details = LoanDetailsModel(workspace: workspace, accountID: id, accountName: name, opening: .notPaying)
					await details.load()
					details.rateText = rate
					details.notPayingSince = try #require(CivilDate.date("2025-01-01"))
					try #require(await details.save(), "\(details.problem ?? "")")
				}
				return (everyday, van, study)
			}
			return try await Interest.on("2025-03-01") {
				_ = try await workspace.quietly { try await $0.maintainAddingInterest() }
				for loan in [van, study] {
					let details = LoanDetailsModel(workspace: workspace, accountID: loan, accountName: "Loan", opening: .payingAgain(date: "2025-03-01"))
					await details.load()
					try #require(await details.save(), "\(details.problem ?? "")")
				}
				guard case .one(let principal) = try #require(await workspace.report { try await $0.kindTarget(.debtPrincipal) }) else { throw CancellationError() }
				let month = try #require(await workspace.budgetMonth(Month(year: 2025, month: 3)))
				let interest = try #require(month.groups.first { !$0.isIncome && !$0.hidden && $0.envelopes.contains { $0.kind == .expense } }?.envelopes.first { $0.kind == .expense }).id
				return Household(workspace: workspace, everyday: everyday, van: van, study: study, principal: principal, interest: interest)
			}
		}

		static func ids(_ workspace: WorkspaceModel) async throws -> [String: String] {
			let accounts = try await RealCoreAccountsTests.accounts(workspace).values
			return Dictionary(uniqueKeysWithValues: accounts.map { ($0.name, $0.id) })
		}

		func bill(_ lines: [BillLine]?, amount: Int64) async throws -> BillsModel {
			let payees = try #require(await workspace.report { try await $0.payees() })
			let payee = try #require(payees.first { $0.transferAccountId == van }).id
			let draft = BillDraft(
				name: "Loans", payeeId: payee, accountId: everyday, amount: .exact(amount: -amount),
				date: .repeat(repeat: BillRepeat(start: paidOnFirst, interval: 1, frequency: .monthly, patterns: [], weekend: nil, end: .never)),
				categoryId: principal, autoPost: false, lines: lines
			)
			try #require(await workspace.perform(.createBill(billId: nil, bill: draft)), "\(String(describing: workspace.alert))")
			let model = BillsModel(workspace: workspace)
			await model.load()
			return model
		}

		private var paidOnFirst: String { Self.paidOn }

		func line(_ loan: String, _ amount: Int64?) async throws -> BillLine {
			let payees = try #require(await workspace.report { try await $0.payees() })
			return BillLine(amount: amount, payeeId: try #require(payees.first { $0.transferAccountId == loan }).id, categoryId: principal, notes: nil)
		}

		func snapshot() async throws -> Snapshot {
			let accounts = try #require(await workspace.report { try await $0.accounts() }).accounts
			func total(_ id: String) throws -> Int64 { try #require(accounts.first { $0.id == id }).total }
			let march = Month(year: 2025, month: 3)
			let month = try #require(await workspace.budgetMonth(march))
			let envelopes = month.groups.filter { !$0.isIncome }.flatMap(\.envelopes)
			func envelope(_ id: String) throws -> EnvelopeRow { try #require(envelopes.first { $0.id == id }) }
			let profit = NetProfitModel(workspace: workspace, thisMonth: march)
			await profit.setCustom(first: march, last: march)
			let report = try #require(profit.report).total
			return Snapshot(
				everyday: try total(everyday), van: try total(van), study: try total(study),
				principal: try envelope(principal).available, interest: try envelope(interest).available,
				toBudget: month.toBudget, held: envelopes.map(\.available).reduce(0, +) + month.toBudget,
				expenses: report.expenses.total, netProfit: report.netProfit.total, debtPaydown: report.debtPaydown.total
			)
		}
	}

	private struct Snapshot: Equatable {
		var everyday, van, study, principal, interest, toBudget, held, expenses, netProfit, debtPaydown: Int64

		/// A payment of `total` with this much of it interest, everywhere it shows.
		func paying(van: Int64 = 0, study: Int64 = 0, interestVan: Int64 = 0, interestStudy: Int64 = 0) -> Snapshot {
			let (total, interest) = (van + study, interestVan + interestStudy)
			var after = self
			after.everyday -= total
			after.van += van - interestVan
			after.study += study - interestStudy
			after.principal -= total - interest
			after.interest -= interest
			after.held -= total
			after.expenses += interest
			after.netProfit -= interest
			after.debtPaydown += total - interest
			return after
		}
	}

	private static func card(_ model: BillsModel) throws -> BillCard {
		let bill = try #require(model.bills.first)
		return try #require(model.card(bill.id))
	}

	private static func typeInterest(_ pay: BillPayModel, _ household: Household, _ typed: [String: String]) async throws {
		for line in pay.lines where line.value.part == .interest {
			let loan = try #require(line.value.loanAccountId)
			pay.choose(envelope: household.interest, for: line)
			line.field?.type(try #require(typed[loan]))
		}
		for line in pay.lines where line.value.part == .escrow { line.field?.type("0") }
		await pay.refresh()
	}

	@Test(arguments: Way.allCases, Answer.allCases)
	func eachAnswerIsTheSameMoneyEverywhere(_ way: Way, _ answer: Answer) async throws {
		try await RealBudget.with { budget in
			let household = try await Household.open(budget.workspace)
			let workspace = budget.workspace
			try await Interest.on(Household.paidOn) {
				let before = try await household.snapshot()
				#expect(before.held == before.everyday, "the budget holds what the accounts do")
				let expected: Snapshot
				switch way {
				case .moveMoney:
					let pay = MoveMoneyModel(workspace: workspace, fromID: household.everyday)
					await pay.load()
					pay.toID = household.van
					pay.typeAmount("300.00")
					await pay.refreshPreview()
					#expect(pay.previewedInterest == Household.newForVan, "what is new is filled in")
					pay.principalCategoryID = household.principal
					pay.interestCategoryID = household.interest
					pay.interest.type("75.00")
					await pay.refreshPreview()
					let twice = try #require(pay.countedTwice)
					#expect(twice.amount == 7_500 - Household.newForVan && twice.newInterest == Household.newForVan)
					#expect(try await household.snapshot() == before, "asking writes nothing")
					let saved = answer == .keep ? await pay.save() : await pay.saveUsingOurInterest()
					try #require(saved, "\(pay.problem ?? "")")
					expected = before.paying(van: 30_000, interestVan: answer == .keep ? 7_500 : Household.newForVan)
				case .billForOneLoan:
					let model = try await household.bill(nil, amount: 30_000)
					let pay = BillPayModel(card: try Self.card(model), model: model)
					await pay.refresh()
					try await Self.typeInterest(pay, household, [household.van: "75.00"])
					#expect(pay.countedTwice.map(\.twice.amount) == [7_500 - Household.newForVan])
					#expect(try await household.snapshot() == before, "asking writes nothing")
					let saved = answer == .keep ? await pay.save() : await pay.saveUsingNewInterest()
					try #require(saved, "\(pay.linesProblem ?? "")")
					expected = before.paying(van: 30_000, interestVan: answer == .keep ? 7_500 : Household.newForVan)
				case .billForTwoLoans:
					let model = try await household.bill([household.line(household.van, 30_000), household.line(household.study, nil)], amount: 50_000)
					let pay = BillPayModel(card: try Self.card(model), model: model)
					await pay.refresh()
					#expect(pay.sections.map(\.loanAccountID) == [household.van, household.study])
					#expect(pay.sections.map(\.total) == [-30_000, -20_000])
					try await Self.typeInterest(pay, household, [household.van: "75.00", household.study: "50.00"])
					#expect(Dictionary(uniqueKeysWithValues: pay.countedTwice.map { ($0.loanAccountId, $0.twice.amount) }) == [household.van: 7_500 - Household.newForVan, household.study: 5_000 - Household.newForStudy])
					#expect(try await household.snapshot() == before, "asking writes nothing")
					let saved = answer == .keep ? await pay.save() : await pay.saveUsingNewInterest()
					try #require(saved, "\(pay.linesProblem ?? "")")
					expected = before.paying(
						van: 30_000, study: 20_000,
						interestVan: answer == .keep ? 7_500 : Household.newForVan, interestStudy: answer == .keep ? 5_000 : Household.newForStudy
					)
				}
				let after = try await household.snapshot()
				#expect(after == expected, "\(way), \(answer)")
				#expect(after.held == after.everyday)
				let paid = try #require(try await RealCoreAccountsTests.allRows(workspace, .account(accountId: household.everyday)).first { $0.date == Household.paidOn })
				#expect(paid.amount == expected.everyday - before.everyday)
				#expect(paid.lines.map(\.amount).reduce(0, +) == paid.amount, "the register's lines add up to it")
				await workspace.undo()
				#expect(try await household.snapshot() == before, "one Undo takes it all back")
				await workspace.redo()
				#expect(try await household.snapshot() == expected, "and Redo puts it back")
			}
		}
	}

	/// The checkbox budgets the principal of the payment that's saved, not of the one first typed.
	@Test(arguments: Answer.allCases) func budgetingThePrincipalFollowsTheAnswer(_ answer: Answer) async throws {
		try await RealBudget.with { budget in
			let household = try await Household.open(budget.workspace)
			try await Interest.on(Household.paidOn) {
				let model = try await household.bill([household.line(household.van, 30_000), household.line(household.study, nil)], amount: 50_000)
				let before = try await household.snapshot()
				let pay = BillPayModel(card: try Self.card(model), model: model)
				await pay.refresh()
				try await Self.typeInterest(pay, household, [household.van: "75.00", household.study: "50.00"])
				pay.budgetsPrincipal = true
				await pay.refresh()
				let saved = answer == .keep ? await pay.save() : await pay.saveUsingNewInterest()
				try #require(saved, "\(pay.linesProblem ?? "")")
				let interest = answer == .keep ? 12_500 : Household.newForVan + Household.newForStudy
				let after = try await household.snapshot()
				#expect(after.principal == before.principal, "budgeted and spent")
				#expect(after.toBudget == before.toBudget - (50_000 - interest))
				#expect(after.interest == before.interest - interest)
				#expect(after.held == after.everyday)
			}
		}
	}

	private static func vanPayment(_ household: Household, _ amount: String, interest: String?, on day: String) async throws -> MoveMoneyModel {
		let pay = MoveMoneyModel(workspace: household.workspace, fromID: household.everyday)
		await pay.load()
		pay.toID = household.van
		pay.date = try #require(CivilDate.date(day))
		pay.typeAmount(amount)
		await pay.refreshPreview()
		pay.principalCategoryID = household.principal
		pay.interestCategoryID = household.interest
		if let interest { pay.interest.type(interest) }
		await pay.refreshPreview()
		return pay
	}

	/// 10,000 yen of savings from March 16, asked about by June 20.
	private static func yenSavings(_ workspace: WorkspaceModel) async throws -> String {
		try await Interest.on("2025-03-16") {
			let accounts = AccountsModel(workspace: workspace)
			await accounts.load()
			try #require(await accounts.create(name: "Rainy day", kind: .savings, startingBalance: 1_000_000))
			let savings = try #require(try await Household.ids(workspace)["Rainy day"])
			try await Interest.turnOn(workspace, savings, lastArrived: "2025-03-16")
			return savings
		}
	}

	/// A yen budget shows whole yen, stores hundredths and adds up as a dollar one does.
	@Test func interestInYenIsAddedEditedSkippedAndPaid() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			let household = try await Household.open(workspace, currency: "JPY")
			try await Interest.on(Household.paidOn) {
				#expect(workspace.format.decimalPlaces == 0)
				let before = try await household.snapshot()
				#expect(try await Self.vanPayment(household, "300", interest: "22", on: Household.paidOn).countedTwice == nil)
				let pay = try await Self.vanPayment(household, "300", interest: "75", on: Household.paidOn)
				let twice = try #require(pay.countedTwice)
				#expect(pay.words.countedTwice(twice, of: pay.previewedInterest) == "We already added this loan's interest through Feb 28, so 53 of this 75 would be counted twice.")
				try #require(await pay.saveUsingOurInterest(), "\(pay.problem ?? "")")
				#expect(try await household.snapshot() == before.paying(van: 30_000, interestVan: Household.newForVan))
			}

			let savings = try await Self.yenSavings(workspace)
			try await Interest.on("2025-06-20") {
				let page = await Interest.page(workspace, savings)
				#expect(page.waiting.map(\.end) == ["2025-04-16", "2025-05-16", "2025-06-16"])
				let first = try #require(page.waiting.first)
				#expect(first.amount == 3_664 && workspace.format.amount(first.amount) == "37")
				#expect(try #require(await page.answers.add(first)).spoken == "Added April's interest, balance 10,037")
				let field = AmountFieldModel(amount: page.waiting[0].amount, style: workspace.numberStyle, reader: CoreAmountReader())
				field.type("36")
				let own = try #require(await field.commit())
				try #require(await page.answers.add(page.waiting[0], amount: own, on: page.waiting[0].end) != nil)
				#expect(await page.answers.skip(try #require(page.waiting.first)))
				#expect(page.waiting.isEmpty)
				let rows = try await RealCoreAccountsTests.allRows(workspace, .account(accountId: savings))
				#expect(rows.map(\.amount).sorted() == [3_600, 3_664, 1_000_000])

				let statements = StatementsModel(workspace: workspace, today: "2025-06-20")
				await statements.setCustom(first: Month(year: 2025, month: 4), last: Month(year: 2025, month: 6))
				await statements.show(.incomeStatement)
				#expect(statements.incomeStatement?.totalRevenue.total == 7_264)
				let tax = TaxSummaryModel(workspace: workspace, thisYear: 2025)
				await tax.load()
				#expect(tax.summary?.buckets.first { $0.bucket == .interestIncome }?.total == 7_264)

				let zip = budget.budgets.appending(path: "Yen.zip")
				await workspace.exportActualZip(to: zip)
				await workspace.closeBudget()
				await workspace.importActualZip(zip)
				try #require(workspace.phase == .open, "\(String(describing: workspace.alert))")
				#expect(workspace.format.decimalPlaces == 0)
				let back = try #require(try await Household.ids(workspace)["Rainy day"])
				#expect(try await Interest.balance(workspace, back) == 1_007_264)
				#expect(await Interest.page(workspace, back).waiting.isEmpty)
			}
		}
	}

	/// 20.84 is new. The lender's whole 21 is the same figure to anyone reading yen.
	@Test func aWholeYenOfNewInterestIsNotCalledCountedTwice() async throws {
		try await RealBudget.with { budget in
			let household = try await Household.open(budget.workspace, currency: "JPY")
			try await Interest.on(Household.paidOn) {
				let pay = try await Self.vanPayment(household, "300", interest: "21", on: "2025-03-14")
				let twice = pay.countedTwice
				withKnownIssue("The warning says 0 of this 21 would be counted twice, over Keep 21 and Use 21") {
					#expect(twice == nil)
				}
			}
		}
	}

	@Test func aYenAccountThatMatchesItsStatementCanBeReconciled() async throws {
		try await RealBudget.with { budget in
			let workspace = budget.workspace
			await workspace.createBudget(CurrencySwitchTests.yen)
			let savings = try await Self.yenSavings(workspace)
			try await Interest.on("2025-04-20") {
				let page = await Interest.page(workspace, savings)
				try #require(await page.answers.add(try #require(page.waiting.first)) != nil)
				let rows = try await RealCoreAccountsTests.allRows(workspace, .account(accountId: savings))
				await workspace.perform(.setCleared(transactionIds: rows.map(\.id), cleared: true))
				let reconcile = ReconcileModel(workspace: workspace, accountID: savings)
				await reconcile.check(1_003_700)
				let result = try #require(reconcile.result)
				#expect(workspace.format.amount(result.cleared) == "10,037" && workspace.format.amount(result.difference) == "0")
				let isBalanced = reconcile.isBalanced
				withKnownIssue("The difference reads 0, but Finish stays off because 0.36 is left") {
					#expect(isBalanced)
				}
			}
		}
	}
}
