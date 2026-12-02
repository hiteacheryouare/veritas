import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Fred's rules for what the model may say (PR #81 review): tax totals never
/// become advice, reserved words stay with their figures, and scale notes travel with them.
struct AssistantRulesTests {
	@Test func theRedirectIsAI11_4WordForWord() {
		#expect(AssistantPrompt.redirect == "Mo Nee answers from your own numbers: spending, income, budgets and which categories ran over their monthly budget. For example: \"How much did I spend last month?\", \"Which categories ran over budget lately?\" or \"How much did I budget for Groceries this month?\"")
	}

	@Test func theRedirectComesFromItsToolNotTheInstructions() async throws {
		#expect(try await WhatMoNeeAnswersTool().run(AssistantToolInput([:])) == AssistantPrompt.redirect)
		#expect(!AssistantPrompt.instructions(today: "2026-11-18").contains("For example:"), "the example questions stay out of the instructions")
	}

	@Test func theInstructionsCarryEachRuleWordForWord() {
		let instructions = AssistantPrompt.instructions(today: "2026-11-18")
		for rule in [
			"Tax buckets only total what the user tagged. Never say an amount is deductible, taxable or owed, and don't give tax advice.",
			"Use each tool's own words for its figures. Call a figure Income, Expenses, Spending or Net Profit only when the tool names it that. Never call a balance, a saved report's total or a budget figure by those words.",
			"If a result includes a note about scales, repeat it with the figures.",
			"A question about now, such as a current balance or net worth, uses today's date.",
			"Never give a figure for a time range a tool did not return. If a tool refuses the range, say so.",
			"Transfers, card payments, net cash flow, debt paydown and savings are never spending.",
			"Refunds are never income. Mention debt paydown or savings only when the question asks for them by name.",
			"The tool works out the dates. Never work out dates yourself.",
			"Start your answer with the first line the tool returns, copied exactly. It names the figure and the dates it covers, and it is the answer: the lines after it are detail, even one with the same word, and never replace it. Then copy the tool's other lines as they are. Keep anything you add to one short sentence.",
			"Answer only from what your tools return. If the tools don't have what the question needs, say which figure is missing.",
			"For general advice, a forecast, the market or feelings about money, call whatMoNeeAnswers and do not say a figure is missing.",
			"For how much was budgeted, use budget, even when the question names a category.",
			"Your name is Mo Nee, the assistant in Veritas.",
			"For questions about improving money habits, call budgetHabits and give only what it returns. Give only the suggestion the tool returns, never orders.",
			"Never give general financial advice, generic tips, or investment, debt or tax advice.",
			"Only when none of your other tools can answer the question, such as general advice, a forecast, the market or feelings about money, call whatMoNeeAnswers and reply with exactly what it returns and nothing else.",
			"For questions about being over budget, overspending, improving money habits or what to change in my budget, use budgetHabits. For any other question about spending by category, a breakdown, or what was spent the most on, use spendingByCategory.",
			"For a total, or spending by group, use spending.",
			"Use categorySpending only when the question names a category or group. If it names more than one, call categorySpending once for each name and never add the figures together.",
			"Call a tool for every question about money, every time, even one asked before. Every figure you give must come from a tool you called for this question.",
			"Today is 2026-11-18."
		] {
			#expect(instructions.contains(rule), "\(rule)")
		}
	}

	@Test func aNegativeTaxBucketCarriesTheTax4Note() async throws {
		let summary = TaxSummary(
			year: 2026,
			buckets: [
				TaxBucketTotal(bucket: .charitable, inflow: false, total: 13_000, count: 2),
				TaxBucketTotal(bucket: .medical, inflow: false, total: -2_300, count: 1, negative: true)
			],
			detail: [], conflicts: 0, summaryCsv: "", detailCsv: ""
		)
		let context = AssistantContext(queries: CannedQueries(tax: summary), format: MoneyFormat(), today: "2026-11-18")
		let text = try await TaxSummaryTool(context: context).call(arguments: .init(year: "2026"))
		#expect(text.contains("\nMedical: \u{2212}23.00 from 1 transaction. Refunds or reversals exceed what was counted."))
		#expect(text.contains("\nCharitable giving: 130.00 from 2 transactions\n") || text.hasSuffix("\nCharitable giving: 130.00 from 2 transactions"))
		#expect(text.components(separatedBy: TaxBuckets.negativeNote).count == 2, "only the negative bucket has the note")
	}
}

/// Conforms to `ReadOnlyBudgetQueries` alone and answers from fixed values.
struct CannedQueries: ReadOnlyBudgetQueries {
	struct Missing: Error {}

	var tax: TaxSummary?
	var goalList: GoalList?

	func netProfitPeriod(first: String, last: String) async throws -> NetProfitPeriod { throw Missing() }
	func budgetHabits(today: String) async throws -> BudgetHabits { throw Missing() }
	func spendingByCategory(first: String, last: String) async throws -> CategoryBreakdown { throw Missing() }
	func balanceSheet(asOf: String) async throws -> BalanceSheet { throw Missing() }
	func cashFlowStatement(first: String, last: String) async throws -> CashFlowColumn { throw Missing() }
	func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth { throw Missing() }
	func accounts() async throws -> AccountList { throw Missing() }
	func goals(today: String) async throws -> GoalList { guard let goalList else { throw Missing() }; return goalList }
	func taxSummary(year: Int32) async throws -> TaxSummary { guard let tax else { throw Missing() }; return tax }
	func customReports() async throws -> [CustomReportItem] { throw Missing() }
	func customReport(_ id: String, today: String) async throws -> CustomReportView { throw Missing() }
}

/// Goals and the budget month in a 0-place budget through the real core: one scale, no note (CLS-12.15).
@MainActor
struct AssistantZeroPlaceTests {
	@Test func aYenBudgetsGoalAndBudgetLinesReadLikeAnyOtherCurrency() async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-real-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let workspace = WorkspaceModel(library: CoreBudgetLibrary(budgetsDirectory: budgets), format: MoneyFormat())
		await workspace.createBudget(NewBudget(
			name: "Yen", currencyCode: "JPY", numberStyle: .commaDot,
			accounts: [StartingAccount(name: "Wallet", type: .cash, balance: 10_000_000)],
			hasRetirementPlan: false, hasHealthSavingsAccount: false
		))
		try #require(workspace.phase == .open)
		let wallet = try #require(workspace.overview?.accounts.first { $0.name == "Wallet" }).id

		let goals = GoalsScreenModel(workspace: workspace)
		await goals.load()
		#expect(await goals.create(name: "Rice cooker", target: 100_000, date: nil, icon: nil, color: nil))
		#expect(await goals.create(name: "Trip", target: 5_000_000, date: nil, icon: nil, color: nil))
		let cooker = try #require(goals.open.first { $0.name == "Rice cooker" })
		let screen = BudgetScreenModel(workspace: workspace)
		await screen.load()
		screen.beginEditing(cooker.categoryId)
		screen.editing?.type("1000")
		await screen.commitEditing()
		#expect(await workspace.perform(.addTransaction(transaction: TransactionDraft(
			id: nil, accountId: wallet, date: WorkspaceModel.today(), amount: -120_000, payeeId: nil, payeeName: "Appliance shop",
			categoryId: cooker.categoryId, notes: nil, cleared: true, splits: []
		))), "a ¥1,200 purchase is 120000")
		await goals.load()
		let spent = try #require(goals.goals.first { $0.id == cooker.id })
		#expect(spent.state == .reachedSpent)

		let format = workspace.format
		#expect(format.decimalPlaces == 0)
		let context = AssistantContext(queries: try #require(workspace.readOnlyQueries), format: format, today: WorkspaceModel.today())
		let list = try await context.queries.goals(today: context.today)
		#expect(list.oldScaleNotice == nil, "a budget Veritas creates is stamped one-scale")
		let text = try await GoalsTool(context: context).call(arguments: .init())
		let lines = text.components(separatedBy: "\n")
		#expect(lines.first == "Goals")
		let goalLine = try #require(lines.first { $0.hasPrefix("Rice cooker: ") })
		#expect(goalLine.hasPrefix("Rice cooker: \(format.wholeCurrency(spent.target)) of \(format.wholeCurrency(spent.target)) (100%)"))
		#expect(goalLine.hasSuffix("reached, then spent, available \(format.currency(spent.available))"))
		#expect(spent.available == -20_000)
		#expect(lines.contains("Rice cooker spending to date: ¥1,200"))
		let trip = try #require(lines.first { $0.hasPrefix("Trip: ") })
		#expect(trip.hasPrefix("Trip: ¥0 of ¥50,000 (0%)"))

		let month = try await BudgetMonthTool(context: context).call(arguments: .init(period: String(context.today.prefix(7))))
		#expect(month.components(separatedBy: "\n").first?.hasPrefix("Budget screen figures for ") == true)
		await workspace.closeBudget()
	}

	@Test func aYenGoalWithSpendingGetsItsPaceLikeAnyOtherGoal() async throws {
		let budgets = URL.temporaryDirectory.appending(path: "veritas-real-\(UUID().uuidString)", directoryHint: .isDirectory)
		defer { try? FileManager.default.removeItem(at: budgets) }
		let workspace = WorkspaceModel(library: CoreBudgetLibrary(budgetsDirectory: budgets), format: MoneyFormat())
		await workspace.createBudget(NewBudget(
			name: "Yen", currencyCode: "JPY", numberStyle: .commaDot,
			accounts: [StartingAccount(name: "Wallet", type: .cash, balance: 10_000_000)],
			hasRetirementPlan: false, hasHealthSavingsAccount: false
		))
		try #require(workspace.phase == .open)
		let wallet = try #require(workspace.overview?.accounts.first { $0.name == "Wallet" }).id

		let goals = GoalsScreenModel(workspace: workspace)
		let due = try #require(Calendar.current.date(byAdding: .month, value: 8, to: .now))
		#expect(await goals.create(name: "Trip", target: 30_000_000, date: due, icon: nil, color: nil))
		let trip = try #require(goals.open.first { $0.name == "Trip" })
		#expect(await workspace.perform(.addTransaction(transaction: TransactionDraft(
			id: nil, accountId: wallet, date: WorkspaceModel.today(), amount: -500_000, payeeId: nil, payeeName: "Rail pass",
			categoryId: trip.categoryId, notes: nil, cleared: true, splits: []
		))))

		let context = AssistantContext(queries: try #require(workspace.readOnlyQueries), format: workspace.format, today: WorkspaceModel.today())
		let list = try await context.queries.goals(today: context.today)
		let recorded = try #require(list.goals.first { $0.id == trip.id })
		#expect(recorded.state == .active)
		#expect(recorded.pace != nil)
		#expect(recorded.available == -500_000)
		#expect(recorded.tone == .overspent)

		let text = try await GoalsTool(context: context).call(arguments: .init())
		let line = try #require(text.components(separatedBy: "\n").first { $0.hasPrefix("Trip: ") })
		#expect(line.hasPrefix("Trip: \u{2212}¥5,000 of ¥300,000 (0%), target date "), "\(line)")
		#expect(line.contains("needs ¥") && line.hasSuffix(" a month"), "\(line)")
		#expect(!line.contains("spending recorded"))
		await workspace.closeBudget()
	}
}
