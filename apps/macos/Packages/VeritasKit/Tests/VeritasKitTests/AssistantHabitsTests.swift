import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// docs/finance/assistant.md AI-10.9's lines, formatted from the core's
/// `budgetHabits` results. The figures themselves are tested in Rust
/// (veritas-ffi assistant.rs, AI-10.10's examples 1 to 16).
struct AssistantHabitsTests {
	static let format = MoneyFormat()
	static let august = Month(year: 2026, month: 8)
	static let september = Month(year: 2026, month: 9)
	static let october = Month(year: 2026, month: 10)
	static let window = [august, september, october]
	static let basis = HabitsText.basis
	static let disclosure = HabitsText.disclosure

	static func category(_ name: String, _ over: UInt32, _ budgeted: UInt32, _ activity: Int64, _ budget: Int64, id: String? = nil, group: String = "Everyday") -> HabitsCategory {
		HabitsCategory(categoryId: id ?? name.lowercased(), name: name, groupName: group, budgetedMonths: budgeted, overMonths: over, averageActivity: activity, averageBudgeted: budget, overage: activity - budget)
	}

	static let example1Shown = [category("Dining", 3, 3, 41_250, 30_000), category("Shopping", 2, 3, 23_010, 15_000), category("Rideshare", 3, 3, 9_600, 6_000)]

	static func text(_ outcome: HabitsOutcome, months: [Month] = window, format: MoneyFormat = format, withCaveats: Bool = false) -> [String] {
		HabitsText.text(BudgetHabits(months: months, outcome: outcome), format: format, withCaveats: withCaveats).components(separatedBy: "\n")
	}

	/// AI-10.10 example 1 in its default form. The two caveat lines follow only for a question that asked.
	static let example1 = [
		"Budget habits, August to October 2026: 3 envelopes ran over their monthly budget in most months.",
		"Dining: over in 3 of 3 months. Average activity $412.50 a month against $300.00 budgeted, $112.50 a month over.",
		"Shopping: over in 2 of 3 months. Average activity $230.10 a month against $150.00 budgeted, $80.10 a month over.",
		"Rideshare: over in 3 of 3 months. Average activity $96.00 a month against $60.00 budgeted, $36.00 a month over.",
		"Bringing Dining back to its monthly budget would free about $112.50 a month (average of 3 budgeted months in August to October 2026)."
	]

	@Test func ex1RyansPreview() {
		#expect(Self.text(.over(qualifying: 3, shown: Self.example1Shown, suggestion: 11_250, suggestionMonths: 3)) == Self.example1)
	}

	@Test func theCaveatLinesFollowOnlyForAQuestionThatAskedForThem() {
		let over = HabitsOutcome.over(qualifying: 3, shown: Self.example1Shown, suggestion: 11_250, suggestionMonths: 3)
		#expect(Self.text(over, withCaveats: true) == Self.example1 + [Self.basis, Self.disclosure])
		let lines = Self.text(over).joined(separator: "\n")
		#expect(!lines.contains("Carryover") && !lines.contains("Hidden envelopes"), "AI-11.7: lines 5 and 6 are absent by default")
	}

	@Test func ex2TheLimitLine() {
		let lines = Self.text(.over(qualifying: 4, shown: Self.example1Shown, suggestion: 11_250, suggestionMonths: 3))
		#expect(lines.first == "Budget habits, August to October 2026: 4 envelopes ran over their monthly budget in most months.")
		#expect(lines[4] == "Showing the 3 largest of 4.")
		#expect(Array(lines[5...]) == Array(Self.example1[4...]))
		#expect(lines.count == 6, "nothing after the suggestion")
	}

	@Test func ex3NothingOver() {
		#expect(Self.text(.nothingOver(largest: [Self.category("Groceries", 1, 3, 44_000, 45_000), Self.category("Gas", 1, 3, 10_000, 10_000)])) == [
			"Budget habits, August to October 2026: no envelope ran over its monthly budget in most months.",
			"Largest envelopes by average activity:",
			"Groceries: average activity $440.00 a month against $450.00 budgeted.",
			"Gas: average activity $100.00 a month against $100.00 budgeted.",
			Self.disclosure
		])
	}

	@Test func theNothingOverClaimKeepsItsScopeSentenceAndAskedForGetsTheBasisToo() {
		let nothing = HabitsOutcome.nothingOver(largest: [Self.category("Gas", 1, 3, 10_000, 10_000)])
		#expect(Self.text(nothing).last == Self.disclosure, "AI-11.7 item 3: 'no category' is a claim about every category")
		#expect(Self.text(nothing, withCaveats: true).suffix(2) == [Self.disclosure, Self.basis])
	}

	@Test func ex5TheSuggestionNamesItsOwnBudgetedMonths() {
		let lines = Self.text(.over(qualifying: 1, shown: [Self.category("Transit", 2, 2, 9_250, 8_000)], suggestion: 1_250, suggestionMonths: 2))
		#expect(lines[1] == "Transit: over in 2 of 2 months. Average activity $92.50 a month against $80.00 budgeted, $12.50 a month over.")
		#expect(lines[2] == "Bringing Transit back to its monthly budget would free about $12.50 a month (average of 2 budgeted months in August to October 2026).")
	}

	@Test func ex8TheShortAnswers() {
		#expect(Self.text(.noHistory, months: []) == ["Budget habits: no complete month of history yet."])
		#expect(Self.text(.oneMonth, months: [Self.october]) == ["Budget habits: only 1 complete month of history (October 2026), so there is no pattern to report yet."])
		#expect(Self.text(.nothingOver(largest: [Self.category("Dining", 1, 2, 36_500, 30_000)]), months: [Self.september, Self.october]).first
			== "Budget habits, September to October 2026: no envelope ran over its monthly budget in most months.")
	}

	@Test func ex10ACurrencyWithout2PlacesIsComparedLikeAnyOther() {
		let yen = MoneyFormat(currencySymbol: "¥", decimalPlaces: 0)
		let lines = Self.text(.over(qualifying: 1, shown: [Self.category("Transit", 2, 2, 925_000, 800_000)], suggestion: 125_000, suggestionMonths: 2), format: yen)
		#expect(lines[1] == "Transit: over in 2 of 2 months. Average activity ¥9,250 a month against ¥8,000 budgeted, ¥1,250 a month over.")
		#expect(lines.count == 3, "no refusal and no scale note")
	}

	@Test func ex11TwoNames() {
		let shown = [Self.category("Misc", 3, 3, 3_000, 1_000, id: "misc-a", group: "Everyday"), Self.category("Misc", 3, 3, 2_000, 1_000, id: "misc-b", group: "Fun")]
		let lines = Self.text(.over(qualifying: 2, shown: shown, suggestion: 2_000, suggestionMonths: 3))
		#expect(lines[1].hasPrefix("Misc in Everyday: over in 3 of 3 months."))
		#expect(lines[2].hasPrefix("Misc in Fun: over in 3 of 3 months."))
		#expect(lines[3].hasPrefix("Bringing Misc in Everyday back"))
	}

	@Test func ex13AWindowAcrossAYear() {
		let months = [Month(year: 2025, month: 11), Month(year: 2025, month: 12), Month(year: 2026, month: 1)]
		let lines = Self.text(.over(qualifying: 1, shown: [Self.category("Dining", 2, 3, 31_000, 30_000)], suggestion: 1_000, suggestionMonths: 3), months: months)
		#expect(Array(lines.prefix(3)) == [
			"Budget habits, November 2025 to January 2026: 1 envelope ran over its monthly budget in most months.",
			"Dining: over in 2 of 3 months. Average activity $310.00 a month against $300.00 budgeted, $10.00 a month over.",
			"Bringing Dining back to its monthly budget would free about $10.00 a month (average of 3 budgeted months in November 2025 to January 2026)."
		])
	}

	@Test func noCategoryHasAMonthlyBudget() {
		let sentence = "No envelope we can compare has a monthly budget in August to October 2026, so there is nothing to compare."
		#expect(Self.text(.noBudgets) == [sentence], "the sentence is the whole finding")
		#expect(Self.text(.noBudgets, withCaveats: true) == [sentence, Self.disclosure])
	}

	@Test func theAnswerNeverSaysSpentOrSpending() {
		for outcome in [HabitsOutcome.over(qualifying: 3, shown: Self.example1Shown, suggestion: 11_250, suggestionMonths: 3), .nothingOver(largest: Self.example1Shown), .noBudgets] {
			let text = Self.text(outcome).joined(separator: "\n").lowercased()
			#expect(!text.contains("spent") && !text.contains("spending"))
		}
	}

	/// Hands the tool a fixed core result, as the evaluation's nothing-over case does.
	struct HabitsQueries: ReadOnlyBudgetQueries {
		struct Unused: Error {}
		let habits: BudgetHabits

		func budgetHabits(today: String) async throws -> BudgetHabits { habits }
		func adviceFigures(today: String) async throws -> AdviceFigures { throw Unused() }
		func spendingByCategory(first: String, last: String) async throws -> CategoryBreakdown { throw Unused() }
		func netProfitPeriod(first: String, last: String) async throws -> NetProfitPeriod { throw Unused() }
		func balanceSheet(asOf: String) async throws -> BalanceSheet { throw Unused() }
		func cashFlowStatement(first: String, last: String) async throws -> CashFlowColumn { throw Unused() }
		func budgetMonth(_ month: Month, today: String) async throws -> BudgetMonth { throw Unused() }
		func accounts() async throws -> AccountList { throw Unused() }
		func goals(today: String) async throws -> GoalList { throw Unused() }
		func taxSummary(year: Int32) async throws -> TaxSummary { throw Unused() }
		func customReports() async throws -> [CustomReportItem] { throw Unused() }
		func customReport(_ id: String, today: String) async throws -> CustomReportView { throw Unused() }
	}

	@Test func theToolFormatsTheCoresResult() async throws {
		let habits = BudgetHabits(months: Self.window, outcome: .over(qualifying: 3, shown: Self.example1Shown, suggestion: 11_250, suggestionMonths: 3))
		let context = AssistantContext(queries: HabitsQueries(habits: habits), format: Self.format, today: "2026-11-22")
		#expect(try await BudgetHabitsTool(context: context).call(arguments: .init()).components(separatedBy: "\n") == Self.example1)
	}
}

/// The tool on the real core and fixtures/synthetic/all-features.
@MainActor
struct AssistantHabitsOnRealBudgetTests {
	@Test func theFixturesHabitsComeFromTheCoreRead() async throws {
		try await RealBudget.with { budget in
			let context = AssistantContext(queries: try #require(budget.workspace.readOnlyQueries), format: budget.workspace.format, today: "2026-11-22")
			let habits = try await context.queries.budgetHabits(today: context.today)
			#expect(habits.months == AssistantHabitsTests.window)
			let lines = try await BudgetHabitsTool(context: context).call(arguments: .init()).components(separatedBy: "\n")
			#expect(lines.joined(separator: "\n") == HabitsText.text(habits, format: context.format))
			#expect(lines.first?.hasPrefix("Budget habits, August to October 2026: ") == true, "\(lines)")
			let asked = try await BudgetHabitsTool(context: context, caveats: .asked).call(arguments: .init()).components(separatedBy: "\n")
			#expect(asked.suffix(2) == [AssistantHabitsTests.basis, AssistantHabitsTests.disclosure] || asked.suffix(2) == [AssistantHabitsTests.disclosure, AssistantHabitsTests.basis])
		}
	}
}
