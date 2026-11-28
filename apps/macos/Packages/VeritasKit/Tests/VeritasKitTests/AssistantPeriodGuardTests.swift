import Foundation
import Testing
import VeritasCore
@testable import VeritasKit

/// AI-6.17 through the real core: a tool that reads time words checks the
/// user's own question first, whatever period the model passed.
@MainActor
struct AssistantPeriodGuardTests {
	static let hint = "Ask again with a period such as this month, so far this month, last month, this year, October 2026, 2026, or 2026-10-01 to 2026-10-15."

	@Test func aDroppedTimeWordAnswersWithTheHintAndNoFigure() async throws {
		try await RealBudget.with { budget in
			let context = AssistantContext(queries: try #require(budget.workspace.readOnlyQueries), format: budget.workspace.format, today: "2026-11-22")
			let asked = AskedQuestion()
			let tools = PeriodGuardedTool.guarding(AssistantTools.all(context), asked: asked, queries: context.queries)
			let spending = try #require(tools.first { $0.name == "spending" })
			let lastYear = AssistantToolInput(["period": .text("last year")])

			asked.text = "How much did I spend over the holidays last year?"
			#expect(try await spending.run(lastYear) == Self.hint, "the model passed only \"last year\"")
			asked.text = "How much did I spend last year?"
			#expect(try await spending.run(lastYear).hasPrefix("Spending, 2025:"))
		}
	}

	@Test func everyToolThatReadsTimeWordsIsGuardedAndNoOther() async throws {
		try await RealBudget.with { budget in
			let context = AssistantContext(queries: try #require(budget.workspace.readOnlyQueries), format: budget.workspace.format, today: "2026-11-22")
			let tools = PeriodGuardedTool.guarding(AssistantTools.all(context), asked: AskedQuestion(), queries: context.queries)
			let guarded = Set(tools.filter { $0 is PeriodGuardedTool }.map(\.name))
			let readsTime = Set(tools.filter { $0.arguments.contains { ["period", "date", "year"].contains($0.name) } }.map(\.name))
			#expect(guarded == readsTime)
			#expect(guarded.isSuperset(of: ["spending", "spendingByCategory", "categorySpending", "income", "netProfit", "cashFlow", "balanceSheet", "taxSummary"]))
			#expect(!guarded.contains("budgetHabits") && !guarded.contains("whatMoNeeAnswers"))
		}
	}
}
