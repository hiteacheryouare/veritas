import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// Fred's rules for what the model may say (PR #81 review): tax totals never
/// become advice, reserved words stay with their figures, and scale notes travel with them.
struct AssistantRulesTests {
	@Test func theRedirectIsAI11_4WordForWord() {
		#expect(AssistantPrompt.redirect == "Mo Nee answers questions about your own numbers, like what's left to budget, what you spent and earned, and which envelopes ran over or have room. It also knows your balances, net worth, goals and upcoming bills. For example: \"How much do I have left to budget?\", \"How much did I spend last month?\" or \"How can I save more?\"")
	}

	@Test func theRedirectComesFromItsToolNotTheInstructions() async throws {
		#expect(try await WhatMoNeeAnswersTool().run(AssistantToolInput([:])) == AssistantPrompt.redirect)
		#expect(!AssistantPrompt.instructions(today: "2026-11-18").contains("For example:"), "the example questions stay out of the instructions")
	}

	/// AI-1.1a, AI-1.2, AI-1.3, AI-7.5, AI-11.3, AI-11.4, AI-11.6, AI-12.7 and AI-14.9.
	static let pinnedSentences = [
		"Call a tool for every question about money, every time, even one asked before. Every figure you give must come from a tool you called for this question.",
		"When a tool answers the question, start your answer with the first line the tool returns, copied exactly. It names the figure and the dates it covers, and it is the answer: the lines after it are detail, even one with the same word, and never replace it. Then copy the tool's other lines as they are. Keep anything you add to one short sentence.",
		"Never give a figure for a time range a tool did not return. If a tool refuses the range, say so.",
		"A category is an envelope, so call it an envelope. Call spending with no envelope Uncategorized.",
		"For how much was budgeted, use budget, even when the question names an envelope.",
		"For questions about being over budget or overspending, call budgetHabits and give only what it returns. Give only the suggestion the tool returns, never orders.",
		"For questions about which envelopes ran under budget or have room, call budgetRoom and give only what it returns.",
		"Say an envelope ran over its budget only when a budgetHabits line says it did. When budgetHabits says no envelope ran over, say that.",
		"Never give general financial advice, generic tips, or investment, debt or tax advice.",
		"Only when none of your other tools can answer the question, such as general advice that is not about the user's own budget, a forecast, the market or feelings about money, call whatMoNeeAnswers and reply with exactly what it returns and nothing else.",
		"Answer only from what your tools return or from the block headed Figures from the budget. If they don't have what the question needs, say which figure is missing.",
		"Use each tool's own words for its figures. Call a figure Income, Expenses, Spending or Net Profit only when the tool names it that. Never call a balance, a saved report's total or a budget figure by those words.",
		"For general advice that is not about the user's own budget, a forecast, the market or feelings about money, call whatMoNeeAnswers and do not say a figure is missing.",
		"For questions about being over budget or overspending, use budgetHabits.",
		"For questions about envelopes under budget or with room in the budget, use budgetRoom.",
		"For any other question about spending by envelope, a breakdown, or what was spent the most on, use spendingByCategory.",
		"For a total, or spending by group, use spending.",
		"For how much was earned, or where it came from, including by envelope, category or source, use income.",
		"Use categorySpending only when the question names an envelope or group. If it names more than one, call categorySpending once for each name and never add the figures together.",
		"When the question comes with a block headed Figures from the budget, that block is a tool result for this question. Do not call budgetHabits or budgetRoom for it, and do not copy its lines.",
		"Answer from the block in at most four plain sentences. Name the envelopes it lists and give their figures exactly as the block prints them, with the block's words activity, budgeted and room and never spent or spending. Say once that the figures are averages a month over the months the block names.",
		"Only when the question asks what to do, you may say that an envelope listed under Room could give some of its room to a savings or goal envelope, or to another envelope, through Move budget, and that an envelope listed under Over budget could be brought back to its budget. Use the words you could for this. Never write you should, you must, you need to, I recommend or consider.",
		"Never suggest moving more than an envelope's Available figure, and never suggest moving money from an envelope whose Available figure is zero or negative.",
		"In an answer built on the block, use only the envelope names and figures that are in it. Never add, subtract, multiply, annualize or round them, and never promise or predict what a change would save.",
		"Never call unspent budget free, extra, spare or unused money, and never say a budget is too high or too low. Never give a generic tip, a rule of thumb, or advice on investing, interest rates, debt payoff, emergency funds or taxes.",
		"When the block lists no room and nothing over budget, say that in one sentence, add the block's sentence about what is not included, and stop. When the block says there is too little history or no budget to compare, say that and stop.",
		"If the block has lines under How these are worked out and what is left out, state them in your own words and add nothing they do not say. Otherwise say nothing about how the figures are worked out.",
		"If the question also asks for a figure the block does not hold, call the tool for that figure and start that part of your answer with the tool's first line, copied exactly."
	]

	@Test func theInstructionsCarryEachRuleWordForWord() {
		let instructions = AssistantPrompt.instructions(today: "2026-11-18")
		for rule in Self.pinnedSentences + [
			"Tax buckets only total what the user tagged. Never say an amount is deductible, taxable or owed, and don't give tax advice.",
			"A question about now, such as a current balance or net worth, uses today's date.",
			"Transfers, card payments, net cash flow, debt paydown and savings are never spending.",
			"Refunds are never income. Mention debt paydown or savings only when the question asks for them by name.",
			"The tool works out the dates. Never work out dates yourself.",
			"Your name is Mo Nee, the assistant in Veritas.",
			"Today is 2026-11-18."
		] {
			#expect(instructions.contains(rule), "\(rule)")
		}
	}

	/// Ryan's round-2 ruling: Mo Nee says envelope. Only these keep the old word:
	/// tool identifiers, the Uncategorized label, and the two sentences that
	/// read a person's "category" as an envelope.
	static let synonym = "A category is an envelope, so call it an envelope."
	static let incomeRoute = "For how much was earned, or where it came from, including by envelope, category or source, use income."
	static let allowed = ["spendingByCategory", "categorySpending", "Uncategorized", synonym, incomeRoute]

	static func saysCategory(_ text: String) -> Bool {
		allowed.reduce(text) { $0.replacingOccurrences(of: $1, with: "") }.lowercased().contains("categor")
	}

	@Test func everythingTheModelAndThePersonReadSaysEnvelope() {
		#expect(Self.pinnedSentences.contains { $0.hasPrefix(Self.synonym) })
		#expect(Self.pinnedSentences.contains(Self.incomeRoute))
		let tools = AssistantTools.all(AssistantContext(queries: CannedQueries(), format: MoneyFormat(), today: "2026-11-18"))
		let read = [AssistantPrompt.instructions(today: "2026-11-18"), AssistantPrompt.redirect, AssistantArguments.nameHint]
			+ tools.flatMap { [$0.description] + $0.arguments.map(\.description) }
		for text in read {
			#expect(!Self.saysCategory(text), "\(text)")
		}
		#expect(AssistantPrompt.instructions(today: "2026-11-18").contains("If a tool says no envelope or group has that name, give the names it suggests and ask which one was meant."))
	}

	/// The lines tools return are built from string literals in Assistant/, so
	/// every literal there, with its interpolations taken out, says envelope.
	@Test func everyLineAToolCanReturnSaysEnvelope() throws {
		let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/VeritasKit/Assistant").standardizedFileURL
		let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
		#expect(files.count > 10)
		var scanned = 0
		for file in files {
			for literal in Self.literals(in: try String(contentsOf: file, encoding: .utf8)) {
				scanned += 1
				#expect(!Self.saysCategory(literal), "\(file.lastPathComponent): \(literal)")
			}
		}
		#expect(scanned > 100)
		#expect(Self.literals(in: #"let a = "Spending by \(x.category(y)) categories" // category"#) == ["Spending by  categories"])
	}

	/// The text of every string literal in Swift source, without its
	/// interpolations, skipping comments. It reads scalars, because a CRLF
	/// checkout makes "\r\n" one Character that never equals "\n".
	static func literals(in source: String) -> [String] {
		let characters = source.unicodeScalars.map(Character.init)
		var found: [String] = []
		var index = 0
		func at(_ offset: Int) -> Character? { index + offset < characters.count ? characters[index + offset] : nil }
		while index < characters.count {
			if characters[index] == "/", at(1) == "/" {
				while index < characters.count, characters[index] != "\n" { index += 1 }
			} else if characters[index] == "/", at(1) == "*" {
				index += 2
				while index < characters.count, !(characters[index] == "*" && at(1) == "/") { index += 1 }
				index += 2
			} else if characters[index] == "\"" {
				let fence = at(1) == "\"" && at(2) == "\"" ? 3 : 1
				index += fence
				var text = ""
				while index < characters.count {
					if characters[index] == "\\", at(1) == "(" {
						var depth = 0
						index += 1
						repeat {
							if characters[index] == "(" { depth += 1 }
							if characters[index] == ")" { depth -= 1 }
							index += 1
						} while depth > 0 && index < characters.count
					} else if characters[index] == "\\" {
						text.append(characters[index])
						if let next = at(1) { text.append(next) }
						index += 2
					} else if characters[index] == "\"", fence == 1 || (at(1) == "\"" && at(2) == "\"") {
						index += fence
						break
					} else {
						text.append(characters[index])
						index += 1
					}
				}
				found.append(text)
			} else {
				index += 1
			}
		}
		return found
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
	var advice: AdviceFigures?
	var adviceError: (any Error)?

	func netProfitPeriod(first: String, last: String) async throws -> NetProfitPeriod { throw Missing() }
	func budgetHabits(today: String) async throws -> BudgetHabits { throw Missing() }
	func adviceFigures(today: String) async throws -> AdviceFigures {
		if let adviceError { throw adviceError }
		guard let advice else { throw Missing() }
		return advice
	}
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
		let (library, panels) = RealBudget.library(in: budgets)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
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
		let (library, panels) = RealBudget.library(in: budgets)
		let workspace = WorkspaceModel(library: library, format: MoneyFormat(), panels: panels)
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
